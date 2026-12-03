//! Which bodies are near enough to touch: their fattened boxes overlap. Two trees — the bodies that never
//! move in one, the rest in the other — so a level's many static bodies are never paired with each
//! other, and each moving body asks both trees once.

const std = @import("std");
const math = @import("math");
const DynamicTree = @import("DynamicTree.zig");

const AABB3f = math.AABB3f;

const BroadPhase = @This();

/// Two bodies whose fat boxes overlap, by what they were added as: `a` below `b`.
pub const Pair = struct { a: u32, b: u32 };

pub const Kind = enum { static, moving };

/// Where a body is in the broad phase: its tree and its leaf there.
pub const Proxy = struct { kind: Kind, leaf: DynamicTree.Proxy };

static: DynamicTree = .{},
moving: DynamicTree = .{},

pub fn deinit(self: *BroadPhase, allocator: std.mem.Allocator) void {
    self.static.deinit(allocator);
    self.moving.deinit(allocator);
}

/// Adds a body of `kind` standing for `owner`, its box already fattened.
pub fn add(self: *BroadPhase, allocator: std.mem.Allocator, owner: u32, box: AABB3f, kind: Kind) std.mem.Allocator.Error!Proxy {
    const tree = switch (kind) {
        .static => &self.static,
        .moving => &self.moving,
    };
    return .{ .kind = kind, .leaf = try tree.insert(allocator, box, owner) };
}

pub fn remove(self: *BroadPhase, proxy: Proxy) void {
    self.treeOf(proxy).remove(proxy.leaf);
}

/// A body now within `tight` is given `fat` unless `tight` is still inside the box it has.
pub fn move(self: *BroadPhase, proxy: Proxy, tight: AABB3f, fat: AABB3f) void {
    _ = self.treeOf(proxy).move(proxy.leaf, tight, fat);
}

fn treeOf(self: *BroadPhase, proxy: Proxy) *DynamicTree {
    return switch (proxy.kind) {
        .static => &self.static,
        .moving => &self.moving,
    };
}

/// Every pair of bodies whose fat boxes overlap, at least one of them moving, each once, sorted by `a`
/// then `b` — the same pairs in the same order however the bodies were added. Into `pairs`, cleared
/// first.
pub fn findPairs(self: *const BroadPhase, allocator: std.mem.Allocator, pairs: *std.ArrayList(Pair)) std.mem.Allocator.Error!void {
    pairs.clearRetainingCapacity();
    const Collect = struct {
        allocator: std.mem.Allocator,
        pairs: *std.ArrayList(Pair),
        owner: u32,
        /// Pairs of two moving bodies are met from both sides: kept from the lower one's.
        both_moving: bool,
        failed: bool = false,

        fn visit(collecting: *@This(), other: u32) bool {
            if (other == collecting.owner) return true;
            if (collecting.both_moving and other < collecting.owner) return true;
            collecting.pairs.append(collecting.allocator, .{ .a = @min(collecting.owner, other), .b = @max(collecting.owner, other) }) catch {
                collecting.failed = true;
                return false;
            };
            return true;
        }
    };
    for (self.moving.nodes.items) |node| {
        // A leaf: no children, and not freed.
        if (node.height != 0) continue;
        var collect: Collect = .{ .allocator = allocator, .pairs = pairs, .owner = node.user, .both_moving = true };
        self.moving.query(node.box, &collect, Collect.visit);
        collect.both_moving = false;
        if (!collect.failed) self.static.query(node.box, &collect, Collect.visit);
        if (collect.failed) return error.OutOfMemory;
    }
    std.mem.sort(Pair, pairs.items, {}, struct {
        fn lessThan(_: void, a: Pair, b: Pair) bool {
            return a.a < b.a or (a.a == b.a and a.b < b.b);
        }
    }.lessThan);
}

const testing = std.testing;

fn randomBox(random: std.Random) AABB3f {
    const low: math.Vec3f = .{ .x = (random.float(f32) - 0.5) * 30, .y = (random.float(f32) - 0.5) * 30, .z = (random.float(f32) - 0.5) * 30 };
    return .{ .min = low, .max = .{ .x = low.x + random.float(f32) * 3, .y = low.y + random.float(f32) * 3, .z = low.z + random.float(f32) * 3 } };
}

test "the pairs are every two overlapping bodies of which one moves, each once, in order, under churn" {
    var prng: std.Random.DefaultPrng = .init(23);
    const random = prng.random();
    var broad: BroadPhase = .{};
    defer broad.deinit(testing.allocator);
    const Body = struct { proxy: ?Proxy = null, kind: Kind = .static };
    var bodies: [150]Body = @splat(.{});
    var pairs: std.ArrayList(Pair) = .empty;
    defer pairs.deinit(testing.allocator);
    for (0..2000) |round| {
        const index = random.uintLessThan(usize, bodies.len);
        const body = &bodies[index];
        if (body.proxy) |proxy| {
            if (random.uintLessThan(u8, 4) == 0) {
                broad.remove(proxy);
                body.* = .{};
            } else if (body.kind == .moving) {
                const box = randomBox(random);
                broad.move(proxy, box, box.expand(0.2));
            }
        } else {
            const kind: Kind = if (random.boolean()) .static else .moving;
            body.* = .{ .proxy = try broad.add(testing.allocator, @intCast(index), randomBox(random).expand(0.2), kind), .kind = kind };
        }
        if (round % 50 != 0) continue;
        try broad.findPairs(testing.allocator, &pairs);
        var expected: std.ArrayList(Pair) = .empty;
        defer expected.deinit(testing.allocator);
        for (bodies, 0..) |first, a| for (bodies[a + 1 ..], a + 1..) |second, b| {
            const first_proxy = first.proxy orelse continue;
            const second_proxy = second.proxy orelse continue;
            if (first.kind == .static and second.kind == .static) continue;
            const first_box = broad.treeOf(first_proxy).fatBox(first_proxy.leaf);
            const second_box = broad.treeOf(second_proxy).fatBox(second_proxy.leaf);
            if (first_box.overlaps(second_box)) try expected.append(testing.allocator, .{ .a = @intCast(a), .b = @intCast(b) });
        };
        try testing.expectEqualSlices(Pair, expected.items, pairs.items);
    }
}

test "the same bodies make the same pairs whatever order they were added in" {
    var prng: std.Random.DefaultPrng = .init(24);
    const random = prng.random();
    var boxes: [100]AABB3f = undefined;
    var kinds: [100]Kind = undefined;
    for (&boxes, &kinds) |*box, *kind| {
        // Grown, so plenty overlap.
        box.* = randomBox(random).expand(2);
        kind.* = if (random.boolean()) .static else .moving;
    }
    var found: [2]std.ArrayList(Pair) = .{ .empty, .empty };
    defer for (&found) |*list| list.deinit(testing.allocator);
    for (&found, 0..) |*list, order| {
        var broad: BroadPhase = .{};
        defer broad.deinit(testing.allocator);
        for (0..boxes.len) |step| {
            const at = if (order == 0) step else boxes.len - 1 - step;
            _ = try broad.add(testing.allocator, @intCast(at), boxes[at], kinds[at]);
        }
        try broad.findPairs(testing.allocator, list);
    }
    try testing.expect(found[0].items.len > 10);
    try testing.expectEqualSlices(Pair, found[0].items, found[1].items);
}

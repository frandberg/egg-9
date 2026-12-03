//! A tree of boxes kept balanced as they are added, moved and removed: each leaf a body's box fattened by
//! a margin, each inner node the box round its two children. A body that moves within its fat box costs
//! nothing; one that leaves it is taken out and put back where it adds least area. Box2D's dynamic tree,
//! its rotations keeping the tree's height near the least it can be.
//!
//! What finds which bodies are near each other (`BroadPhase`) — every pair of leaves whose boxes overlap,
//! within a tree or between two (`findOverlapsWithin`, `findOverlapsWith`) — and what a query asks first:
//! every leaf whose box meets a box (`query`), or a ray (`castRay`).

const std = @import("std");
const math = @import("math");

const AABB3f = math.AABB3f;

const DynamicTree = @This();

/// A leaf's handle: stable from `insert` until `remove`.
pub const Proxy = u32;

const none: u32 = std.math.maxInt(u32);

const Node = struct {
    box: AABB3f,
    parent: u32 = none,
    first: u32 = none,
    second: u32 = none,
    /// A leaf is 0; a free node's height is -1.
    height: i32 = 0,
    /// What a leaf stands for, as its inserter gave it.
    user: u32 = 0,

    fn isLeaf(self: Node) bool {
        return self.first == none;
    }
};

/// How deep a search's stack goes: a balanced tree of a few billion leaves is far shallower.
const max_stack = 256;

nodes: std.ArrayList(Node) = .empty,
root: u32 = none,
/// The first free node, each free node's `parent` the next.
free: u32 = none,
leaves: u32 = 0,

pub fn deinit(self: *DynamicTree, allocator: std.mem.Allocator) void {
    self.nodes.deinit(allocator);
}

/// Adds a leaf of `box`, already fattened as its caller wants it, standing for `owner`.
pub fn insert(self: *DynamicTree, allocator: std.mem.Allocator, box: AABB3f, owner: u32) std.mem.Allocator.Error!Proxy {
    // The leaf and the parent it may need, so nothing after this can fail.
    try self.nodes.ensureUnusedCapacity(allocator, 2);
    const leaf = self.takeNode();
    self.nodes.items[leaf] = .{ .box = box, .user = owner };
    self.insertLeaf(leaf);
    self.leaves += 1;
    return leaf;
}

/// Takes the leaf out. Its handle is free for a later `insert`.
pub fn remove(self: *DynamicTree, proxy: Proxy) void {
    self.removeLeaf(proxy);
    self.freeNode(proxy);
    self.leaves -= 1;
}

/// Gives the leaf `box` if `tight` — where it is now — has left its box: re-placed where it adds least.
/// Whether it was.
pub fn move(self: *DynamicTree, proxy: Proxy, tight: AABB3f, box: AABB3f) bool {
    if (self.nodes.items[proxy].box.containsBox(tight)) return false;
    self.removeLeaf(proxy);
    self.nodes.items[proxy].box = box;
    self.insertLeaf(proxy);
    return true;
}

/// The leaf's fat box.
pub fn fatBox(self: *const DynamicTree, proxy: Proxy) AABB3f {
    return self.nodes.items[proxy].box;
}

/// What the leaf stands for.
pub fn user(self: *const DynamicTree, proxy: Proxy) u32 {
    return self.nodes.items[proxy].user;
}

/// Two nodes to be met with each other, by a walk of a tree against itself or another.
pub const NodePair = [2]u32;

/// Calls `visit(context, a, b)` once for every two of this tree's leaves whose boxes overlap, `a` and
/// `b` their users in no set order. The tree walked against itself, each subtree met with the subtrees
/// it overlaps — the larger opened first — so no leaf is looked for from the root, and what is near in
/// the world is met together. `stack` is scratch, kept by the caller for its capacity.
pub fn findOverlapsWithin(self: *const DynamicTree, allocator: std.mem.Allocator, stack: *std.ArrayList(NodePair), context: anytype, comptime visit: fn (@TypeOf(context), u32, u32) std.mem.Allocator.Error!void) std.mem.Allocator.Error!void {
    if (self.root == none) return;
    stack.clearRetainingCapacity();
    try stack.append(allocator, .{ self.root, self.root });
    while (stack.pop()) |pair| {
        const a = self.nodes.items[pair[0]];
        if (pair[0] == pair[1]) {
            // A subtree against itself: each child against itself, and the two against each other.
            if (a.isLeaf()) continue;
            try stack.appendSlice(allocator, &.{ .{ a.first, a.first }, .{ a.second, a.second }, .{ a.first, a.second } });
            continue;
        }
        try self.meet(allocator, stack, self, pair, context, visit);
    }
}

/// Calls `visit(context, mine, theirs)` once for every leaf of this tree and leaf of `other` whose boxes
/// overlap, by their users, walking the two trees against each other. `stack` is scratch.
pub fn findOverlapsWith(self: *const DynamicTree, other: *const DynamicTree, allocator: std.mem.Allocator, stack: *std.ArrayList(NodePair), context: anytype, comptime visit: fn (@TypeOf(context), u32, u32) std.mem.Allocator.Error!void) std.mem.Allocator.Error!void {
    if (self.root == none or other.root == none) return;
    stack.clearRetainingCapacity();
    try stack.append(allocator, .{ self.root, other.root });
    while (stack.pop()) |pair| try self.meet(allocator, stack, other, pair, context, visit);
}

/// One step of a walk: this tree's node `pair[0]` met with `other`'s node `pair[1]` — the leaves' users
/// visited if both are leaves, else the larger opened and each of its children met with the other.
fn meet(self: *const DynamicTree, allocator: std.mem.Allocator, stack: *std.ArrayList(NodePair), other: *const DynamicTree, pair: NodePair, context: anytype, comptime visit: fn (@TypeOf(context), u32, u32) std.mem.Allocator.Error!void) std.mem.Allocator.Error!void {
    const a = self.nodes.items[pair[0]];
    const b = other.nodes.items[pair[1]];
    if (!a.box.overlaps(b.box)) return;
    if (a.isLeaf() and b.isLeaf()) return visit(context, a.user, b.user);
    if (b.isLeaf() or (!a.isLeaf() and a.box.surfaceArea() >= b.box.surfaceArea())) {
        try stack.appendSlice(allocator, &.{ .{ a.first, pair[1] }, .{ a.second, pair[1] } });
    } else {
        try stack.appendSlice(allocator, &.{ .{ pair[0], b.first }, .{ pair[0], b.second } });
    }
}

/// Calls `visit(context, user)` for every leaf whose box overlaps `box`, until it returns `false`.
pub fn query(self: *const DynamicTree, box: AABB3f, context: anytype, comptime visit: fn (@TypeOf(context), u32) bool) void {
    if (self.root == none) return;
    var stack: [max_stack]u32 = undefined;
    var waiting: usize = 1;
    stack[0] = self.root;
    while (waiting > 0) {
        waiting -= 1;
        const node = self.nodes.items[stack[waiting]];
        if (!node.box.overlaps(box)) continue;
        if (node.isLeaf()) {
            if (!visit(context, node.user)) return;
            continue;
        }
        std.debug.assert(waiting + 2 <= max_stack);
        stack[waiting] = node.first;
        stack[waiting + 1] = node.second;
        waiting += 2;
    }
}

/// Calls `visit(context, user, limit)` for every leaf whose box `ray` enters no farther than the limit,
/// which starts at `max_t`; `visit` returns the new limit — a nearer hit cuts the rest of the search —
/// or a negative one to stop.
pub fn castRay(self: *const DynamicTree, ray: math.Ray3f, max_t: f32, context: anytype, comptime visit: fn (@TypeOf(context), u32, f32) f32) void {
    if (self.root == none) return;
    var limit = max_t;
    var stack: [max_stack]u32 = undefined;
    var waiting: usize = 1;
    stack[0] = self.root;
    while (waiting > 0) {
        waiting -= 1;
        const node = self.nodes.items[stack[waiting]];
        const entry = ray.intersectBox(node.box) orelse continue;
        if (entry > limit) continue;
        if (node.isLeaf()) {
            limit = visit(context, node.user, limit);
            if (limit < 0) return;
            continue;
        }
        stack[waiting] = node.first;
        stack[waiting + 1] = node.second;
        waiting += 2;
    }
}

/// The tree's height: a leaf alone is 0.
pub fn height(self: *const DynamicTree) i32 {
    return if (self.root == none) 0 else self.nodes.items[self.root].height;
}

/// A free node, or a new one at the end of the list, which has room: `insert` made it, and a re-insert
/// takes the parent its removal freed.
fn takeNode(self: *DynamicTree) u32 {
    if (self.free != none) {
        const node = self.free;
        self.free = self.nodes.items[node].parent;
        return node;
    }
    self.nodes.appendAssumeCapacity(.{ .box = .empty });
    return @intCast(self.nodes.items.len - 1);
}

fn freeNode(self: *DynamicTree, node: u32) void {
    self.nodes.items[node] = .{ .box = .empty, .parent = self.free, .height = -1 };
    self.free = node;
}

fn insertLeaf(self: *DynamicTree, leaf: u32) void {
    const nodes = self.nodes.items;
    if (self.root == none) {
        self.root = leaf;
        nodes[leaf].parent = none;
        return;
    }
    // Down the side that grows least, by the surface area the leaf would add there.
    const box = nodes[leaf].box;
    var at = self.root;
    while (!nodes[at].isLeaf()) {
        const area = nodes[at].box.surfaceArea();
        const combined = nodes[at].box.merge(box).surfaceArea();
        // Here: a new parent of this node and the leaf.
        const cost = 2 * combined;
        // Further down: the area every node passed through grows by.
        const inherited = 2 * (combined - area);
        const first_cost = descendCost(nodes[nodes[at].first], box) + inherited;
        const second_cost = descendCost(nodes[nodes[at].second], box) + inherited;
        if (cost < first_cost and cost < second_cost) break;
        at = if (first_cost <= second_cost) nodes[at].first else nodes[at].second;
    }
    const sibling = at;
    // A new parent for the sibling and the leaf, where the sibling was.
    const old_parent = self.nodes.items[sibling].parent;
    const new_parent = self.takeNode();
    const all = self.nodes.items;
    all[new_parent] = .{ .box = box.merge(all[sibling].box), .parent = old_parent, .first = sibling, .second = leaf, .height = all[sibling].height + 1 };
    all[sibling].parent = new_parent;
    all[leaf].parent = new_parent;
    if (old_parent == none) {
        self.root = new_parent;
    } else if (all[old_parent].first == sibling) {
        all[old_parent].first = new_parent;
    } else {
        all[old_parent].second = new_parent;
    }
    self.refit(all[leaf].parent);
}

/// What putting `box` somewhere under `node` adds at least: the node's own growth if it is a leaf — a new
/// parent beside it — else its growth alone.
fn descendCost(node: Node, box: AABB3f) f32 {
    const combined = node.box.merge(box).surfaceArea();
    return if (node.isLeaf()) combined else combined - node.box.surfaceArea();
}

fn removeLeaf(self: *DynamicTree, leaf: u32) void {
    const nodes = self.nodes.items;
    if (leaf == self.root) {
        self.root = none;
        return;
    }
    const parent = nodes[leaf].parent;
    const grandparent = nodes[parent].parent;
    const sibling = if (nodes[parent].first == leaf) nodes[parent].second else nodes[parent].first;
    if (grandparent == none) {
        self.root = sibling;
        nodes[sibling].parent = none;
    } else {
        if (nodes[grandparent].first == parent) nodes[grandparent].first = sibling else nodes[grandparent].second = sibling;
        nodes[sibling].parent = grandparent;
    }
    self.freeNode(parent);
    if (grandparent != none) self.refit(grandparent);
}

/// From `start` up to the root: each node balanced, its box and height made its children's again.
fn refit(self: *DynamicTree, start: u32) void {
    var at = start;
    while (at != none) {
        at = self.balance(at);
        const nodes = self.nodes.items;
        const first = nodes[at].first;
        const second = nodes[at].second;
        nodes[at].height = 1 + @max(nodes[first].height, nodes[second].height);
        nodes[at].box = nodes[first].box.merge(nodes[second].box);
        at = nodes[at].parent;
    }
}

/// If `a`'s children differ in height by more than one, the taller child rotated up into `a`'s place;
/// the node now where `a` was.
fn balance(self: *DynamicTree, a: u32) u32 {
    const nodes = self.nodes.items;
    if (nodes[a].isLeaf() or nodes[a].height < 2) return a;
    const b = nodes[a].first;
    const c = nodes[a].second;
    const lean = nodes[c].height - nodes[b].height;
    if (lean > 1) return self.rotate(a, c, b, .second);
    if (lean < -1) return self.rotate(a, b, c, .first);
    return a;
}

const Side = enum { first, second };

/// `up`, the child of `a` on `side`, put in `a`'s place: `a` takes `up`'s shorter child, `up` keeps its
/// taller and takes `a`. `other` is `a`'s child on the other side.
fn rotate(self: *DynamicTree, a: u32, up: u32, other: u32, side: Side) u32 {
    const nodes = self.nodes.items;
    const f = nodes[up].first;
    const g = nodes[up].second;
    nodes[up].first = a;
    nodes[up].parent = nodes[a].parent;
    nodes[a].parent = up;
    if (nodes[up].parent == none) {
        self.root = up;
    } else if (nodes[nodes[up].parent].first == a) {
        nodes[nodes[up].parent].first = up;
    } else {
        nodes[nodes[up].parent].second = up;
    }
    const taller, const shorter = if (nodes[f].height > nodes[g].height) .{ f, g } else .{ g, f };
    nodes[up].second = taller;
    switch (side) {
        .second => nodes[a].second = shorter,
        .first => nodes[a].first = shorter,
    }
    nodes[shorter].parent = a;
    nodes[a].box = nodes[other].box.merge(nodes[shorter].box);
    nodes[up].box = nodes[a].box.merge(nodes[taller].box);
    nodes[a].height = 1 + @max(nodes[other].height, nodes[shorter].height);
    nodes[up].height = 1 + @max(nodes[a].height, nodes[taller].height);
    return up;
}

const testing = std.testing;

fn randomBox(random: std.Random, spread: f32) AABB3f {
    const low: math.Vec3f = .{ .x = (random.float(f32) - 0.5) * spread, .y = (random.float(f32) - 0.5) * spread, .z = (random.float(f32) - 0.5) * spread };
    return .{ .min = low, .max = .{ .x = low.x + random.float(f32) * 2, .y = low.y + random.float(f32) * 2, .z = low.z + random.float(f32) * 2 } };
}

/// Every node's box holds its children's and its height is one more than the taller's, every parent
/// names its children back, and the leaves are as many as were inserted.
fn expectSound(tree: *const DynamicTree) !void {
    if (tree.root == none) return try testing.expectEqual(@as(u32, 0), tree.leaves);
    var leaves: u32 = 0;
    var stack: std.ArrayList(u32) = .empty;
    defer stack.deinit(testing.allocator);
    try stack.append(testing.allocator, tree.root);
    try testing.expectEqual(none, tree.nodes.items[tree.root].parent);
    while (stack.pop()) |at| {
        const node = tree.nodes.items[at];
        if (node.isLeaf()) {
            leaves += 1;
            try testing.expectEqual(@as(i32, 0), node.height);
            continue;
        }
        for ([2]u32{ node.first, node.second }) |child| {
            try testing.expectEqual(at, tree.nodes.items[child].parent);
            try testing.expect(node.box.containsBox(tree.nodes.items[child].box));
            try stack.append(testing.allocator, child);
        }
        const heights = [2]i32{ tree.nodes.items[node.first].height, tree.nodes.items[node.second].height };
        try testing.expectEqual(1 + @max(heights[0], heights[1]), node.height);
        // Balanced: no child more than one taller than its sibling.
        try testing.expect(@abs(heights[0] - heights[1]) <= 1);
    }
    try testing.expectEqual(tree.leaves, leaves);
}

test "a box's query finds every leaf it overlaps and no other, under inserts, moves and removals" {
    var prng: std.Random.DefaultPrng = .init(21);
    const random = prng.random();
    var tree: DynamicTree = .{};
    defer tree.deinit(testing.allocator);
    const Body = struct { proxy: ?Proxy = null, box: AABB3f = .empty };
    var bodies: [200]Body = @splat(.{});
    for (0..3000) |round| {
        const index = random.uintLessThan(usize, bodies.len);
        const body = &bodies[index];
        if (body.proxy) |proxy| {
            if (random.uintLessThan(u8, 4) == 0) {
                tree.remove(proxy);
                body.* = .{};
            } else {
                // A small step now and then a jump, as bodies move.
                const step: math.Vec3f = .{ .x = (random.float(f32) - 0.5) * 0.3, .y = (random.float(f32) - 0.5) * 0.3, .z = (random.float(f32) - 0.5) * 0.3 };
                const moved: AABB3f = if (random.uintLessThan(u8, 5) == 0) randomBox(random, 40) else .{ .min = math.Vector.add(body.box.min, step), .max = math.Vector.add(body.box.max, step) };
                _ = tree.move(proxy, moved, moved.expand(0.5));
                body.box = moved;
            }
        } else {
            const box = randomBox(random, 40);
            body.* = .{ .proxy = try tree.insert(testing.allocator, box.expand(0.5), @intCast(index)), .box = box };
        }
        if (round % 100 != 0) continue;
        try expectSound(&tree);
        const probe = randomBox(random, 40).expand(3);
        var found = try std.DynamicBitSet.initEmpty(testing.allocator, bodies.len);
        defer found.deinit();
        const Collect = struct {
            fn visit(set: *std.DynamicBitSet, user_index: u32) bool {
                std.debug.assert(!set.isSet(user_index));
                set.set(user_index);
                return true;
            }
        };
        tree.query(probe, &found, Collect.visit);
        for (bodies, 0..) |other, at| {
            // Every body whose box meets the probe is found, and only those whose fat box does.
            if (other.proxy != null and other.box.overlaps(probe)) try testing.expect(found.isSet(at));
            if (found.isSet(at)) try testing.expect(other.proxy != null and tree.fatBox(other.proxy.?).overlaps(probe));
        }
    }
}

test "a tree of many leaves inserted in a line stays about as shallow as a balanced one" {
    var tree: DynamicTree = .{};
    defer tree.deinit(testing.allocator);
    // In a row along x, the order that makes an unbalanced tree a list.
    for (0..1024) |at| {
        const x: f32 = @floatFromInt(at);
        _ = try tree.insert(testing.allocator, .{ .min = .{ .x = x, .y = 0, .z = 0 }, .max = .{ .x = x + 0.5, .y = 0.5, .z = 0.5 } }, @intCast(at));
    }
    try expectSound(&tree);
    // 1024 leaves balanced are 10 deep; an AVL tree is at most about 1.44 times that.
    try testing.expect(tree.height() <= 15);
}

test "a moved leaf within its fat box stays where it is" {
    var tree: DynamicTree = .{};
    defer tree.deinit(testing.allocator);
    const box: AABB3f = .{ .min = .{ .x = 0, .y = 0, .z = 0 }, .max = .{ .x = 1, .y = 1, .z = 1 } };
    const proxy = try tree.insert(testing.allocator, box.expand(0.5), 7);
    try testing.expect(!tree.move(proxy, box.expand(0.2), box.expand(0.7)));
    try testing.expectEqual(box.expand(0.5), tree.fatBox(proxy));
    const away: AABB3f = .{ .min = .{ .x = 3, .y = 0, .z = 0 }, .max = .{ .x = 4, .y = 1, .z = 1 } };
    try testing.expect(tree.move(proxy, away, away.expand(0.5)));
    try testing.expectEqual(@as(u32, 7), tree.user(proxy));
}

test "a ray visits the leaves whose boxes it enters within the limit, nearer hits cutting the rest" {
    var prng: std.Random.DefaultPrng = .init(22);
    const random = prng.random();
    var tree: DynamicTree = .{};
    defer tree.deinit(testing.allocator);
    var boxes: [300]AABB3f = undefined;
    for (&boxes, 0..) |*box, at| {
        box.* = randomBox(random, 30);
        _ = try tree.insert(testing.allocator, box.*, @intCast(at));
    }
    for (0..200) |_| {
        const ray: math.Ray3f = .{
            .origin = .{ .x = (random.float(f32) - 0.5) * 40, .y = (random.float(f32) - 0.5) * 40, .z = (random.float(f32) - 0.5) * 40 },
            .direction = .{ .x = random.float(f32) - 0.5, .y = random.float(f32) - 0.5, .z = random.float(f32) - 0.5 },
        };
        // The nearest box entered, by the tree and by looking at every one.
        const Nearest = struct {
            boxes: []const AABB3f,
            ray: math.Ray3f,
            best: ?u32 = null,
            best_t: f32 = 0,
            fn visit(self: *@This(), index: u32, limit: f32) f32 {
                const entry = self.ray.intersectBox(self.boxes[index]) orelse return limit;
                if (entry > limit) return limit;
                if (self.best == null or entry < self.best_t or (entry == self.best_t and index < self.best.?)) {
                    self.best = index;
                    self.best_t = entry;
                }
                return entry;
            }
        };
        var nearest: Nearest = .{ .boxes = &boxes, .ray = ray };
        tree.castRay(ray, 100, &nearest, Nearest.visit);
        var expected: ?u32 = null;
        var expected_t: f32 = 100;
        for (boxes, 0..) |box, at| {
            const entry = ray.intersectBox(box) orelse continue;
            if (entry < expected_t or (entry == expected_t and expected != null and at < expected.?)) {
                expected = @intCast(at);
                expected_t = entry;
            }
        }
        if (expected == null) {
            try testing.expectEqual(@as(?u32, null), nearest.best);
        } else {
            try testing.expectApproxEqAbs(expected_t, ray.intersectBox(boxes[nearest.best.?]).?, 1e-5);
        }
    }
}

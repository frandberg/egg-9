//! Where a scene's entities are in the world, and which are whose: an entity's `parent` component made
//! into each entity's children, a parent-first order, and each world placement — its `transform` placed
//! in its parent's world placement, all the way up.
//!
//! The scene holds nothing but each child's one `parent` uuid; a `Hierarchy` is computed from it by
//! whoever needs it — an app when it builds its live world, an editor when it draws — and is good for
//! as long as the scene it was built from is unchanged. Nothing walks it each frame on the engine's
//! behalf; a live world following a moving parent is the app's (the recipe is the last test here).

const std = @import("std");
const asset = @import("asset");
const math = @import("math");
const entities = @import("../entities/entities.zig");
const scene = @import("scenes.zig");

const SceneData = scene.SceneData;
const EntityUuid = asset.EntityUuid;
const WorldTransform = entities.WorldTransform;

/// What building a hierarchy does with a parent that names no entity of the scene, or a chain of
/// parents that comes back to where it started.
pub const BrokenParent = enum {
    /// Fail with `error.UnknownParent` or `error.ParentCycle`: a scene loaded to be played is placed
    /// as written or not at all.
    fail,
    /// Treat the entity as having no parent — for a cycle, the one whose parent closes it: a scene
    /// being edited is drawn whatever else is wrong. `broken` lists each such entity.
    as_root,
};

/// The first entity of `authored`, in uuid order, with no transform: every entity of a scene is
/// somewhere, so each has one, as each has a tag. `null` when none lacks one. An override entry is
/// not an entity of its own and needs none (`OverrideEntry`); a prefab's root has none — an instance
/// is where its own transform says — and is never asked about. A load refuses a scene holding one
/// (`scene.load`); a tool checks before saving.
pub fn findUntransformed(authored: *const SceneData) ?EntityUuid {
    for (authored.uuids()) |uuid| if (!authored.has(uuid, .transform) and !scene.isOverrideEntry(authored, uuid)) return uuid;
    return null;
}

/// A scene's parents made into children, a parent-first order and each entity's world placement.
/// Owns its memory and borrows nothing from the scene.
pub const Hierarchy = struct {
    allocator: std.mem.Allocator,
    /// Every entity, each after its parent and its parent's earlier children with all theirs: roots in
    /// uuid order, each followed by its descendants, children in uuid order. An entity's descendants
    /// are the run straight after it (`descendants`).
    order: []EntityUuid,
    nodes: std.AutoArrayHashMapUnmanaged(EntityUuid, Node),
    /// The entities whose parent was treated as absent (`BrokenParent.as_root`), in uuid order.
    broken: []EntityUuid,
    /// Every node's `children`, each a run of this.
    children_buffer: []EntityUuid,

    const Node = struct {
        parent: ?EntityUuid,
        world: WorldTransform,
        /// Where it is in `order`; its descendants are the `descendant_count` after it.
        index: usize,
        descendant_count: usize,
        /// Its children: `order`'s entries are not contiguous by parent, so they are listed apart.
        children: []EntityUuid,
    };

    pub const BuildError = std.mem.Allocator.Error || error{ UnknownParent, ParentCycle };

    /// The hierarchy of an empty scene: what a holder starts with before it first builds one.
    pub fn init(allocator: std.mem.Allocator) Hierarchy {
        return .{ .allocator = allocator, .order = &.{}, .nodes = .empty, .broken = &.{}, .children_buffer = &.{} };
    }

    /// The hierarchy of `authored`. Every entity of a scene has a transform (`findUntransformed`); one
    /// that does not — a scene not yet checked, an editor's mid-edit — is placed at its parent's origin,
    /// or the world's, rather than failing what is drawn. A parent that names nothing, or a cycle of
    /// parents, is `broken`'s to decide.
    pub fn build(allocator: std.mem.Allocator, authored: *const SceneData, broken: BrokenParent) BuildError!Hierarchy {
        const uuids = authored.uuids();
        var self: Hierarchy = .init(allocator);
        errdefer self.deinit();
        try self.nodes.ensureTotalCapacity(allocator, uuids.len);
        for (uuids) |uuid| self.nodes.putAssumeCapacity(uuid, .{
            .parent = null,
            .world = undefined,
            .index = undefined,
            .descendant_count = 0,
            .children = &.{},
        });

        var broken_list: std.ArrayList(EntityUuid) = .empty;
        defer broken_list.deinit(allocator);

        // Each entity's parent, as written, unless it names nothing.
        var parented = authored.constQuery(&.{.parent});
        while (parented.next()) |entity| {
            if (self.nodes.contains(entity.parent.*) and !entity.parent.eql(entity.uuid)) {
                self.nodes.getPtr(entity.uuid).?.parent = entity.parent.*;
            } else switch (broken) {
                .fail => return if (entity.parent.eql(entity.uuid)) error.ParentCycle else error.UnknownParent,
                .as_root => try broken_list.append(allocator, entity.uuid),
            }
        }

        // A cycle has no root to be reached from: each chain of parents is walked up until it reaches
        // a root or a chain already walked, and one that comes back onto itself is a cycle, broken
        // where it closes.
        const State = enum { unwalked, walking, walked };
        const states = try allocator.alloc(State, uuids.len);
        defer allocator.free(states);
        @memset(states, .unwalked);
        for (0..uuids.len) |start| {
            var at = start;
            while (states[at] == .unwalked) {
                states[at] = .walking;
                const above = self.nodes.values()[at].parent orelse break;
                const above_index = self.nodes.getIndex(above).?;
                if (states[above_index] == .walking) {
                    switch (broken) {
                        .fail => return error.ParentCycle,
                        .as_root => {
                            self.nodes.values()[at].parent = null;
                            try broken_list.append(allocator, uuids[at]);
                        },
                    }
                    break;
                }
                at = above_index;
            }
            // Everything walked from `start` is walked now: up to a root, a walked chain or the break.
            at = start;
            while (states[at] == .walking) {
                states[at] = .walked;
                const above = self.nodes.values()[at].parent orelse break;
                at = self.nodes.getIndex(above).?;
            }
        }
        std.mem.sort(EntityUuid, broken_list.items, {}, lessThan);
        self.broken = try broken_list.toOwnedSlice(allocator);

        // Children, in uuid order, each list a run of one buffer handed out per parent.
        const counts = try allocator.alloc(usize, uuids.len);
        defer allocator.free(counts);
        @memset(counts, 0);
        for (self.nodes.values()) |node| if (node.parent) |above| {
            counts[self.nodes.getIndex(above).?] += 1;
        };
        self.children_buffer = try allocator.alloc(EntityUuid, uuids.len);
        self.order = try allocator.alloc(EntityUuid, uuids.len);
        var next: usize = 0;
        for (self.nodes.values(), counts) |*node, count| {
            node.children = self.children_buffer[next..][0..0];
            next += count;
        }
        for (uuids, self.nodes.values()) |uuid, node| if (node.parent) |above| {
            const list = &self.nodes.getPtr(above).?.children;
            list.* = list.ptr[0 .. list.len + 1];
            list.*[list.len - 1] = uuid;
        };

        // Parent first, depth first: each root, then each of its children with all of theirs.
        var stack: std.ArrayList(EntityUuid) = .empty;
        defer stack.deinit(allocator);
        var placed: usize = 0;
        var roots = std.mem.reverseIterator(uuids);
        while (roots.next()) |uuid| if (self.nodes.get(uuid).?.parent == null) try stack.append(allocator, uuid);
        while (stack.pop()) |uuid| {
            const node = self.nodes.getPtr(uuid).?;
            node.index = placed;
            self.order[placed] = uuid;
            placed += 1;
            const local = if (authored.constGet(uuid, .transform)) |transform| transform.transform2D() else math.Transform2D.identity;
            node.world = if (node.parent) |above|
                .fromTransform2D(self.nodes.get(above).?.world.transform2D().compose(local))
            else
                .fromTransform2D(local);
            var i = node.children.len;
            while (i > 0) {
                i -= 1;
                try stack.append(allocator, node.children[i]);
            }
        }
        std.debug.assert(placed == uuids.len);
        // Each entity's descendants are the run after it, up to the next entity that is not one.
        var i = self.order.len;
        while (i > 0) {
            i -= 1;
            const node = self.nodes.getPtr(self.order[i]).?;
            for (node.children) |child| node.descendant_count += 1 + self.nodes.get(child).?.descendant_count;
        }
        return self;
    }

    pub fn deinit(self: *Hierarchy) void {
        self.allocator.free(self.order);
        self.allocator.free(self.children_buffer);
        self.allocator.free(self.broken);
        self.nodes.deinit(self.allocator);
        self.* = undefined;
    }

    /// Where `uuid` is in the world: its transform placed in its parent's world placement, all the way
    /// up — position, turn, scale and depth. The world's origin for an entity the hierarchy was not
    /// built with. Composed by `math.Transform2D.compose`, which is exact unless a non-uniformly
    /// scaled parent has a child turned by other than a quarter; then the skew is dropped.
    pub fn world(self: *const Hierarchy, uuid: EntityUuid) WorldTransform {
        const node = self.nodes.get(uuid) orelse return .fromTransform2D(math.Transform2D.identity);
        return node.world;
    }

    /// Its parent, as placed: `null` for a root, an entity the hierarchy does not hold, and one whose
    /// parent was broken (`BrokenParent.as_root`).
    pub fn parent(self: *const Hierarchy, uuid: EntityUuid) ?EntityUuid {
        return (self.nodes.get(uuid) orelse return null).parent;
    }

    /// Its children, in uuid order.
    pub fn children(self: *const Hierarchy, uuid: EntityUuid) []const EntityUuid {
        return (self.nodes.get(uuid) orelse return &.{}).children;
    }

    /// Its children, their children and so on, parent first.
    pub fn descendants(self: *const Hierarchy, uuid: EntityUuid) []const EntityUuid {
        const node = self.nodes.get(uuid) orelse return &.{};
        return self.order[node.index + 1 ..][0..node.descendant_count];
    }

    /// Whether `ancestor` is `of`'s parent, its parent's parent, and so on. An entity is not its own.
    pub fn isAncestor(self: *const Hierarchy, ancestor: EntityUuid, of: EntityUuid) bool {
        const node = self.nodes.get(ancestor) orelse return false;
        const other = self.nodes.get(of) orelse return false;
        return other.index > node.index and other.index <= node.index + node.descendant_count;
    }
};

fn lessThan(_: void, a: EntityUuid, b: EntityUuid) bool {
    return a.value < b.value;
}

fn testUuid(n: u8) EntityUuid {
    return .fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

fn expectUuids(expected: []const u8, actual: []const EntityUuid) !void {
    try std.testing.expectEqual(expected.len, actual.len);
    for (expected, actual) |n, uuid| try std.testing.expect(uuid.eql(testUuid(n)));
}

test "a child is placed in its parent's world placement, all the way up, and listed after it" {
    var authored: SceneData = .init(std.testing.allocator);
    defer authored.deinit();
    // Uuid order is not parent-first here: the grandchild (2) sorts before its parent's parent (3).
    try authored.put(testUuid(3), .{ .transform = .{ .position = .{ .x = 10, .y = 0, .z = 0.5 }, .scale = .{ .x = 2, .y = 2 } } });
    try authored.put(testUuid(1), .{ .parent = testUuid(3), .transform = .{ .position = .{ .x = 1, .y = 0, .z = 0.25 }, .rotation = std.math.pi / 2.0 } });
    try authored.put(testUuid(2), .{ .parent = testUuid(1), .transform = .{ .position = .{ .x = 0, .y = 1, .z = 0.1 } } });
    try authored.put(testUuid(4), .{ .transform = .{ .position = .{ .x = -5, .y = 0, .z = 0 } } });
    var placed = try Hierarchy.build(std.testing.allocator, &authored, .fail);
    defer placed.deinit();

    // 1 is 1 unit right of 3 at twice the size: (12, 0), depth 0.75, turned a quarter.
    const one = placed.world(testUuid(1));
    try std.testing.expectApproxEqAbs(@as(f32, 12), one.position.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 0.75), one.position.z, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 2), one.scale.x, 1e-5);
    // 2 is 1 unit up 1's own y, which the quarter turn points along the world's -x, at 1's size:
    // (12 - 2, 0), depth 0.85.
    const two = placed.world(testUuid(2));
    try std.testing.expectApproxEqAbs(@as(f32, 10), two.position.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 0), two.position.y, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 0.85), two.position.z, 1e-5);
    // A root is where its transform says.
    try std.testing.expectEqual(@as(f32, -5), placed.world(testUuid(4)).position.x);

    try expectUuids(&.{ 3, 1, 2, 4 }, placed.order);
    try expectUuids(&.{1}, placed.children(testUuid(3)));
    try expectUuids(&.{ 1, 2 }, placed.descendants(testUuid(3)));
    try expectUuids(&.{}, placed.descendants(testUuid(4)));
    try std.testing.expect(placed.parent(testUuid(2)).?.eql(testUuid(1)));
    try std.testing.expectEqual(@as(?EntityUuid, null), placed.parent(testUuid(3)));
    try std.testing.expect(placed.isAncestor(testUuid(3), testUuid(2)));
    try std.testing.expect(!placed.isAncestor(testUuid(2), testUuid(3)));
    try std.testing.expect(!placed.isAncestor(testUuid(4), testUuid(2)));
    try std.testing.expect(!placed.isAncestor(testUuid(3), testUuid(3)));
}

test "children are listed in uuid order, each followed by its own" {
    var authored: SceneData = .init(std.testing.allocator);
    defer authored.deinit();
    try authored.put(testUuid(1), .{});
    try authored.put(testUuid(9), .{ .parent = testUuid(1) });
    try authored.put(testUuid(5), .{ .parent = testUuid(1) });
    try authored.put(testUuid(7), .{ .parent = testUuid(5) });
    var placed = try Hierarchy.build(std.testing.allocator, &authored, .fail);
    defer placed.deinit();
    try expectUuids(&.{ 5, 9 }, placed.children(testUuid(1)));
    try expectUuids(&.{ 1, 5, 7, 9 }, placed.order);
    try expectUuids(&.{7}, placed.descendants(testUuid(5)));
}

test "an entity with no transform is found, the first in uuid order" {
    var authored: SceneData = .init(std.testing.allocator);
    defer authored.deinit();
    try authored.put(testUuid(1), .{ .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } } });
    try std.testing.expectEqual(@as(?EntityUuid, null), findUntransformed(&authored));
    try authored.put(testUuid(5), .{});
    try authored.put(testUuid(3), .{ .tag = try .fromText("sky") });
    try std.testing.expect(findUntransformed(&authored).?.eql(testUuid(3)));
}

test "an entity with no transform is placed where its parent is, or at the origin" {
    var authored: SceneData = .init(std.testing.allocator);
    defer authored.deinit();
    try authored.put(testUuid(1), .{});
    try authored.put(testUuid(2), .{ .parent = testUuid(1), .transform = .{ .position = .{ .x = 3, .y = 4, .z = 0 } } });
    try authored.put(testUuid(3), .{ .parent = testUuid(2) });
    var placed = try Hierarchy.build(std.testing.allocator, &authored, .fail);
    defer placed.deinit();
    try std.testing.expectEqual(@as(f32, 0), placed.world(testUuid(1)).position.x);
    try std.testing.expectEqual(@as(f32, 3), placed.world(testUuid(3)).position.x);
    try std.testing.expectEqual(@as(f32, 4), placed.world(testUuid(3)).position.y);
}

test "a parent naming nothing, or parents in a cycle, fail the build or are broken where they close" {
    var unknown: SceneData = .init(std.testing.allocator);
    defer unknown.deinit();
    try unknown.put(testUuid(1), .{ .parent = testUuid(8) });
    try std.testing.expectError(error.UnknownParent, Hierarchy.build(std.testing.allocator, &unknown, .fail));

    var own: SceneData = .init(std.testing.allocator);
    defer own.deinit();
    try own.put(testUuid(1), .{ .parent = testUuid(1) });
    try std.testing.expectError(error.ParentCycle, Hierarchy.build(std.testing.allocator, &own, .fail));

    // 1 → 2 → 3 → 1, and 4 under 3: nothing here is a root.
    var cycle: SceneData = .init(std.testing.allocator);
    defer cycle.deinit();
    try cycle.put(testUuid(1), .{ .parent = testUuid(2) });
    try cycle.put(testUuid(2), .{ .parent = testUuid(3) });
    try cycle.put(testUuid(3), .{ .parent = testUuid(1) });
    try cycle.put(testUuid(4), .{ .parent = testUuid(3), .transform = .{ .position = .{ .x = 1, .y = 0, .z = 0 } } });
    try std.testing.expectError(error.ParentCycle, Hierarchy.build(std.testing.allocator, &cycle, .fail));

    // As roots: each broken entity is listed, and every entity is placed exactly once.
    inline for (.{ &unknown, &own, &cycle }) |broken_scene| {
        var placed = try Hierarchy.build(std.testing.allocator, broken_scene, .as_root);
        defer placed.deinit();
        try std.testing.expectEqual(@as(usize, 1), placed.broken.len);
        try std.testing.expectEqual(broken_scene.count(), placed.order.len);
        for (broken_scene.uuids()) |uuid| {
            var found: usize = 0;
            for (placed.order) |listed| found += @intFromBool(listed.eql(uuid));
            try std.testing.expectEqual(@as(usize, 1), found);
        }
    }
    var placed = try Hierarchy.build(std.testing.allocator, &cycle, .as_root);
    defer placed.deinit();
    // Walked from 1, the cycle closes at 3, whose parent (1) was already being walked; 3 is then the
    // root, its children 2 and 4, and 2's child 1.
    try expectUuids(&.{3}, placed.broken);
    try expectUuids(&.{ 3, 2, 1, 4 }, placed.order);
}

test "a live world follows a moving parent: the recipe" {
    // The engine builds no live world (`entities`), so following a parent that moves is the app's:
    // keep each child's own transform and its parent's live handle, and after whatever moves the
    // parents, place each child again — parent first, in the hierarchy's order, kept from load. A
    // dynamic body is physics' and is not placed this way; a kinematic or a static one is moved to
    // where its entity is placed.
    const utils = @import("utils");
    const Live = struct {
        local: math.Transform2D,
        parent: ?utils.SlotHandle(.entity),
        world: math.Transform2D,
    };
    var authored: SceneData = .init(std.testing.allocator);
    defer authored.deinit();
    try authored.put(testUuid(2), .{ .parent = testUuid(1), .transform = .{ .position = .{ .x = 1, .y = 0, .z = 0.05 } } });
    try authored.put(testUuid(1), .{ .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0.4 } } });
    try authored.put(testUuid(3), .{ .parent = testUuid(2), .transform = .{ .position = .{ .x = 0, .y = 1, .z = 0 } } });
    var placed = try Hierarchy.build(std.testing.allocator, &authored, .fail);
    defer placed.deinit();

    var world: utils.SlotMap(.entity, Live) = .init(std.testing.allocator);
    defer world.deinit();
    var handles: std.AutoHashMapUnmanaged(EntityUuid, utils.SlotHandle(.entity)) = .empty;
    defer handles.deinit(std.testing.allocator);
    // Parent first, so each parent's handle exists before its children ask for it.
    var order: std.ArrayList(utils.SlotHandle(.entity)) = .empty;
    defer order.deinit(std.testing.allocator);
    for (placed.order) |uuid| {
        const parent = if (placed.parent(uuid)) |above| handles.get(above).? else null;
        const handle = try world.create(.{
            .local = authored.constGet(uuid, .transform).?.transform2D(),
            .parent = parent,
            .world = placed.world(uuid).transform2D(),
        });
        try handles.put(std.testing.allocator, uuid, handle);
        try order.append(std.testing.allocator, handle);
    }

    // The root moves, turned a quarter; its children follow when placed again.
    const root = world.get(handles.get(testUuid(1)).?).?;
    root.world.translation.x = 5;
    root.world.rotation = std.math.pi / 2.0;
    for (order.items) |handle| {
        const live = world.get(handle).?;
        const parent = world.get(live.parent orelse continue).?;
        live.world = parent.world.compose(live.local);
    }
    const child = world.get(handles.get(testUuid(2)).?).?.world;
    try std.testing.expectApproxEqAbs(@as(f32, 5), child.translation.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 1), child.translation.y, 1e-5);
    // The grandchild, 1 up its parent's turned y: 1 to the left of it.
    const grandchild = world.get(handles.get(testUuid(3)).?).?.world;
    try std.testing.expectApproxEqAbs(@as(f32, 4), grandchild.translation.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 1), grandchild.translation.y, 1e-5);
}

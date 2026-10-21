//! What a gizmo drag does beyond ImGuizmo's own conventions (`imgui.gizmo.compose`/`apply`): which
//! handles the editor shows, putting a move on the grid, and carrying the rest of a selection.
//!
//! **A move snaps to the grid, not by the step.** ImGuizmo's own snapping counts steps from where the
//! drag began, so an entity at 0.3 moves to 0.8 and 1.3 — never onto a line the grid draws. A move is
//! handed to ImGuizmo unsnapped and its answer put on the grid here (`snap`), on the axes it moved: a
//! drag along X leaves Y where it was, on a line or not. Turns and stretches use ImGuizmo's snapping,
//! which counts degrees and factors from the start, which is what a step of those means.
//!
//! **A drag is in the world; what it writes is relative to the parent.** The handles sit where the
//! entity is drawn, so the drag, the grid and carrying the selection all work on world placements
//! (`entities.WorldTransform`), and `localize` turns the answer back into the entity's own transform.

const std = @import("std");
const engine = @import("egg-9");
const imgui = @import("imgui_integration");
const grid = @import("grid.zig");
const Selection = @import("../document/Selection.zig");

const math = engine.math;
const Transform = engine.entities.Transform;
const WorldTransform = engine.entities.WorldTransform;

/// The handles the editor shows: W, E, R.
pub const Operation = enum {
    translate,
    rotate,
    scale,

    pub fn handles(self: Operation) imgui.gizmo.Operation {
        return switch (self) {
            .translate => .translate,
            .rotate => .rotate,
            .scale => .scale,
        };
    }
};

/// `after` — a move's answer from `gizmo.apply` — with the axes it moved put on the grid of `step`.
pub fn snap(before: WorldTransform, after: WorldTransform, step: f32) WorldTransform {
    var snapped = after;
    if (after.position.x != before.position.x) snapped.position.x = grid.snapped(after.position.x, step);
    if (after.position.y != before.position.y) snapped.position.y = grid.snapped(after.position.y, step);
    return snapped;
}

/// What a drag of the primary does to another selected entity: moved by the same amount, or turned
/// and stretched about the primary's position — so a selection moves, turns and scales as one piece.
/// The same fields as `gizmo.apply`, and never z. All three are where each is in the world.
pub fn carry(operation: Operation, primary_before: WorldTransform, primary_after: WorldTransform, other: WorldTransform) WorldTransform {
    var after = other;
    const pivot = primary_before.xy();
    const offset = math.Vec2f{ .x = other.position.x - pivot.x, .y = other.position.y - pivot.y };
    switch (operation) {
        .translate => {
            after.position.x += primary_after.position.x - primary_before.position.x;
            after.position.y += primary_after.position.y - primary_before.position.y;
        },
        .rotate => {
            const angle = primary_after.rotation - primary_before.rotation;
            const turned = math.rotate(offset, angle);
            after.position.x = pivot.x + turned.x;
            after.position.y = pivot.y + turned.y;
            after.rotation += angle;
        },
        .scale => {
            // The stretch is along the primary's own axes: the offset is taken into its frame,
            // stretched there and turned back.
            const factor = math.Vec2f{
                .x = ratio(primary_after.scale.x, primary_before.scale.x),
                .y = ratio(primary_after.scale.y, primary_before.scale.y),
            };
            const local = math.rotate(offset, -primary_before.rotation);
            const stretched = math.rotate(.{ .x = local.x * factor.x, .y = local.y * factor.y }, primary_before.rotation);
            after.position.x = pivot.x + stretched.x;
            after.position.y = pivot.y + stretched.y;
            after.scale.x *= factor.x;
            after.scale.y *= factor.y;
        },
    }
    return after;
}

/// What an entity's own transform becomes when a drag moves it from `world_before` to `world_after`:
/// relative to `parent`, its parent's world placement, or the world itself for a root. Only what the
/// drag changed is written — position, turn or scale, each compared in the world — so the rest of
/// `local_before` keeps its exact value rather than gaining a rounding from going to the world and
/// back; and never z, which a 2D handle does not move.
pub fn localize(local_before: Transform, world_before: WorldTransform, world_after: WorldTransform, parent: ?WorldTransform) Transform {
    const local_after: Transform = if (parent) |above| local: {
        const placed = above.transform2D().localize(world_after.transform2D());
        break :local .{ .position = placed.translation, .rotation = placed.rotation, .scale = placed.scale };
    } else .{ .position = world_after.position, .rotation = world_after.rotation, .scale = world_after.scale };
    var after = local_before;
    if (world_after.position.x != world_before.position.x or world_after.position.y != world_before.position.y) {
        after.position.x = local_after.position.x;
        after.position.y = local_after.position.y;
    }
    if (world_after.rotation != world_before.rotation) after.rotation = local_after.rotation;
    if (world_after.scale.x != world_before.scale.x or world_after.scale.y != world_before.scale.y) after.scale = local_after.scale;
    return after;
}

/// Whether a drag leaves `uuid` to its ancestor: one of its ancestors is selected too, and moving it
/// moves `uuid` with it. Moved itself as well, it would go twice as far.
pub fn movesWithAncestor(hierarchy: *const engine.scene.Hierarchy, selection: *const Selection, uuid: engine.asset.EntityUuid) bool {
    var at = hierarchy.parent(uuid);
    while (at) |ancestor| : (at = hierarchy.parent(ancestor)) {
        if (selection.contains(ancestor)) return true;
    }
    return false;
}

fn ratio(after: f32, before: f32) f32 {
    return if (before == 0) 1 else after / before;
}

const tolerance = 1e-5;

test "a move snaps the axes it moved to the grid, and leaves the others" {
    const before = WorldTransform.fromRoot(.{ .position = .{ .x = 0.3, .y = 0.3, .z = 0 } });
    var moved = before;
    moved.position.x = 1.13;
    const after = snap(before, moved, 0.5);
    try std.testing.expectEqual(math.Vec3f{ .x = 1, .y = 0.3, .z = 0 }, after.position);
}

test "the rest of a selection turns about the primary" {
    const primary = WorldTransform.fromRoot(.{ .position = .{ .x = 1, .y = 1, .z = 0 } });
    var turned_primary = primary;
    turned_primary.rotation = std.math.pi / 2.0;
    const other = WorldTransform.fromRoot(.{ .position = .{ .x = 3, .y = 1, .z = 0.7 }, .rotation = 0.1 });
    const after = carry(.rotate, primary, turned_primary, other);
    // Two to the right of the pivot, a quarter turn on: two above it.
    try std.testing.expectApproxEqAbs(@as(f32, 1), after.position.x, tolerance);
    try std.testing.expectApproxEqAbs(@as(f32, 3), after.position.y, tolerance);
    try std.testing.expectEqual(@as(f32, 0.7), after.position.z);
    try std.testing.expectApproxEqAbs(@as(f32, 0.1 + std.math.pi / 2.0), after.rotation, tolerance);
}

test "the rest of a selection stretches along the primary's axes" {
    // The primary turned a quarter, so its x axis is the world's y; doubling it doubles the others'
    // distance along world y and their own x scale.
    const primary = WorldTransform.fromRoot(.{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = std.math.pi / 2.0 });
    var stretched = primary;
    stretched.scale.x = 2;
    const other = WorldTransform.fromRoot(.{ .position = .{ .x = 1, .y = 1, .z = 0 }, .scale = .{ .x = -1, .y = 1 } });
    const after = carry(.scale, primary, stretched, other);
    try std.testing.expectApproxEqAbs(@as(f32, 1), after.position.x, tolerance);
    try std.testing.expectApproxEqAbs(@as(f32, 2), after.position.y, tolerance);
    try std.testing.expectEqual(math.Vec2f{ .x = -2, .y = 1 }, after.scale);
}

test "a drag of a child writes its own transform, relative to its parent, and only what it changed" {
    // The parent at (10, 0), turned a quarter and twice the size: a child 1 along its x is at (10, 2).
    const parent = WorldTransform.fromRoot(.{ .position = .{ .x = 10, .y = 0, .z = 0.5 }, .rotation = std.math.pi / 2.0, .scale = .{ .x = 2, .y = 2 } });
    const local = Transform{ .position = .{ .x = 1, .y = 0, .z = 0.25 }, .rotation = 0.3, .scale = .{ .x = 1.5, .y = 1 } };
    const world_before = WorldTransform.fromTransform2D(parent.transform2D().compose(local.transform2D()));
    // Moved 2 to the right in the world: 1 down the parent's y, at its size.
    var world_after = world_before;
    world_after.position.x += 2;
    const after = localize(local, world_before, world_after, parent);
    try std.testing.expectApproxEqAbs(@as(f32, 1), after.position.x, tolerance);
    try std.testing.expectApproxEqAbs(@as(f32, -1), after.position.y, tolerance);
    // Untouched, exactly: no rounding through the world and back.
    try std.testing.expectEqual(local.rotation, after.rotation);
    try std.testing.expectEqual(local.scale, after.scale);
    try std.testing.expectEqual(local.position.z, after.position.z);
    // A root's is the world's, exactly.
    const root = localize(local, WorldTransform.fromRoot(local), .fromRoot(.{ .position = .{ .x = 4, .y = 0, .z = 0.25 }, .rotation = 0.3, .scale = .{ .x = 1.5, .y = 1 } }), null);
    try std.testing.expectEqual(@as(f32, 4), root.position.x);
    try std.testing.expectEqual(@as(f32, 0), root.position.y);
}

test "a selected entity whose ancestor is selected too is left to move with it" {
    const allocator = std.testing.allocator;
    const uuid = struct {
        fn of(n: u8) engine.asset.EntityUuid {
            return .fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
        }
    }.of;
    var scene: engine.scene.Scene = .init(allocator);
    defer scene.deinit();
    try scene.put(uuid(1), .{});
    try scene.put(uuid(2), .{ .parent = uuid(1) });
    try scene.put(uuid(3), .{ .parent = uuid(2) });
    try scene.put(uuid(4), .{});
    var placed = try engine.scene.Hierarchy.build(allocator, &scene, .fail);
    defer placed.deinit();
    var selection: Selection = .{};
    defer selection.deinit(allocator);
    try selection.setMany(allocator, &.{ uuid(1), uuid(3), uuid(4) }, false);
    try std.testing.expect(!movesWithAncestor(&placed, &selection, uuid(1)));
    // Its grandparent is selected: it goes with it.
    try std.testing.expect(movesWithAncestor(&placed, &selection, uuid(3)));
    try std.testing.expect(!movesWithAncestor(&placed, &selection, uuid(4)));
}

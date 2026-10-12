//! What a gizmo drag does beyond ImGuizmo's own conventions (`imgui.gizmo.compose`/`apply`): which
//! handles the editor shows, putting a move on the grid, and carrying the rest of a selection.
//!
//! **A move snaps to the grid, not by the step.** ImGuizmo's own snapping counts steps from where the
//! drag began, so an entity at 0.3 moves to 0.8 and 1.3 — never onto a line the grid draws. A move is
//! handed to ImGuizmo unsnapped and its answer put on the grid here (`snap`), on the axes it moved: a
//! drag along X leaves Y where it was, on a line or not. Turns and stretches use ImGuizmo's snapping,
//! which counts degrees and factors from the start, which is what a step of those means.

const std = @import("std");
const engine = @import("egg-9");
const imgui = @import("imgui_integration");
const grid = @import("grid.zig");

const math = engine.math;
const Transform = engine.scene.Transform;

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
pub fn snap(before: Transform, after: Transform, step: f32) Transform {
    var snapped = after;
    if (after.position.x != before.position.x) snapped.position.x = grid.snapped(after.position.x, step);
    if (after.position.y != before.position.y) snapped.position.y = grid.snapped(after.position.y, step);
    return snapped;
}


/// What a drag of the primary does to another selected entity: moved by the same amount, or turned
/// and stretched about the primary's position — so a selection moves, turns and scales as one piece.
/// The same fields as `gizmo.apply`, and never z.
pub fn carry(operation: Operation, primary_before: Transform, primary_after: Transform, other: Transform) Transform {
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
            const turned = rotated(offset, angle);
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
            const local = rotated(offset, -primary_before.rotation);
            const stretched = rotated(.{ .x = local.x * factor.x, .y = local.y * factor.y }, primary_before.rotation);
            after.position.x = pivot.x + stretched.x;
            after.position.y = pivot.y + stretched.y;
            after.scale.x *= factor.x;
            after.scale.y *= factor.y;
        },
    }
    return after;
}

fn ratio(after: f32, before: f32) f32 {
    return if (before == 0) 1 else after / before;
}

fn rotated(v: math.Vec2f, angle: f32) math.Vec2f {
    const cos = @cos(angle);
    const sin = @sin(angle);
    return .{ .x = v.x * cos - v.y * sin, .y = v.x * sin + v.y * cos };
}

const tolerance = 1e-5;

test "a move snaps the axes it moved to the grid, and leaves the others" {
    const before = Transform{ .position = .{ .x = 0.3, .y = 0.3, .z = 0 } };
    var moved = before;
    moved.position.x = 1.13;
    const after = snap(before, moved, 0.5);
    try std.testing.expectEqual(math.Vec3f{ .x = 1, .y = 0.3, .z = 0 }, after.position);
}

test "the rest of a selection turns about the primary" {
    const primary = Transform{ .position = .{ .x = 1, .y = 1, .z = 0 } };
    var turned_primary = primary;
    turned_primary.rotation = std.math.pi / 2.0;
    const other = Transform{ .position = .{ .x = 3, .y = 1, .z = 0.7 }, .rotation = 0.1 };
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
    const primary = Transform{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = std.math.pi / 2.0 };
    var stretched = primary;
    stretched.scale.x = 2;
    const other = Transform{ .position = .{ .x = 1, .y = 1, .z = 0 }, .scale = .{ .x = -1, .y = 1 } };
    const after = carry(.scale, primary, stretched, other);
    try std.testing.expectApproxEqAbs(@as(f32, 1), after.position.x, tolerance);
    try std.testing.expectApproxEqAbs(@as(f32, 2), after.position.y, tolerance);
    try std.testing.expectEqual(math.Vec2f{ .x = -2, .y = 1 }, after.scale);
}

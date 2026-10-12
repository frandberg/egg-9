//! What a gizmo drag does to the transforms it moves: the matrix ImGuizmo is handed for an entity, and
//! what its answer writes back — to the primary selection, and carried to the rest.
//!
//! **Only what the operation changes is written, and never z.** ImGuizmo hands back a whole matrix,
//! and decomposing all of it would round every field through trigonometry on every frame of a drag,
//! and would undo two things the matrix cannot hold:
//! - **a flip.** A matrix with a negative scale is a rotation by 180° to ImGuizmo; it is given the
//!   scale's magnitudes and the sign is put back on the way out, so a mirrored sprite stays mirrored
//!   when turned or stretched;
//! - **turns past a full circle.** The angle read back is in (−π, π], so a rotation of 7 rad would come
//!   back as 0.72; the drag's *change* is added instead.
//! Depth is the entity's draw order, not something a 2D handle can move.
//!
//! **A move snaps to the grid, not by the step.** ImGuizmo's own snapping counts steps from where the
//! drag began, so an entity at 0.3 moves to 0.8 and 1.3 — never onto a line the grid draws. A move is
//! handed to ImGuizmo unsnapped and its answer put on the grid here, on the axes it moved: a drag
//! along X leaves Y where it was, on a line or not. Turns and stretches use ImGuizmo's snapping, which
//! counts degrees and factors from the start, which is what a step of those means.

const std = @import("std");
const engine = @import("egg-9");
const grid = @import("grid.zig");

const math = engine.math;
const Transform = engine.scene.Transform;

pub const Operation = enum { translate, rotate, scale };

/// Column-major, as ImGuizmo reads it.
pub const Matrix = [16]f32;

/// The matrix ImGuizmo is handed for `transform`: its position, its rotation about z, and the
/// magnitudes of its scale.
pub fn compose(transform: Transform) Matrix {
    const cos = @cos(transform.rotation);
    const sin = @sin(transform.rotation);
    const sx = @abs(transform.scale.x);
    const sy = @abs(transform.scale.y);
    return .{
        cos * sx,              sin * sx,              0, 0,
        -sin * sy,             cos * sy,              0, 0,
        0,                     0,                     1, 0,
        transform.position.x, transform.position.y, transform.position.z, 1,
    };
}

/// `before` with what `operation` changed between the matrix it was handed and the one it returned;
/// a move put on the grid of `grid_step` when it is given.
pub fn apply(operation: Operation, before: Transform, handed: Matrix, returned: Matrix, grid_step: ?f32) Transform {
    var after = before;
    switch (operation) {
        .translate => {
            const step = grid_step orelse 0;
            if (returned[12] != handed[12]) after.position.x = grid.snapped(returned[12], step);
            if (returned[13] != handed[13]) after.position.y = grid.snapped(returned[13], step);
        },
        .rotate => after.rotation = before.rotation + turn(handed, returned),
        .scale => {
            after.scale.x = std.math.copysign(axisLength(returned, 0), before.scale.x);
            after.scale.y = std.math.copysign(axisLength(returned, 1), before.scale.y);
        },
    }
    return after;
}

/// What a drag of the primary does to another selected entity: moved by the same amount, or turned
/// and stretched about the primary's position — so a selection moves, turns and scales as one piece.
/// The same fields as `apply`, and never z.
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

/// The angle the drag turned the matrix through, in (−π, π]: a frame's drag never turns half a circle.
fn turn(handed: Matrix, returned: Matrix) f32 {
    const delta = std.math.atan2(returned[1], returned[0]) - std.math.atan2(handed[1], handed[0]);
    return delta - std.math.tau * @round(delta / std.math.tau);
}

fn axisLength(matrix: Matrix, axis: usize) f32 {
    return @sqrt(matrix[axis * 4] * matrix[axis * 4] + matrix[axis * 4 + 1] * matrix[axis * 4 + 1]);
}

fn ratio(after: f32, before: f32) f32 {
    return if (before == 0) 1 else after / before;
}

fn rotated(v: math.Vec2f, angle: f32) math.Vec2f {
    const cos = @cos(angle);
    const sin = @sin(angle);
    return .{ .x = v.x * cos - v.y * sin, .y = v.x * sin + v.y * cos };
}

/// `matrix` turned by `angle` about its own position — what a rotate handle hands back.
fn turnedBy(matrix: Matrix, angle: f32) Matrix {
    var result = matrix;
    for (0..2) |column| {
        const turned = rotated(.{ .x = matrix[column * 4], .y = matrix[column * 4 + 1] }, angle);
        result[column * 4] = turned.x;
        result[column * 4 + 1] = turned.y;
    }
    return result;
}

const tolerance = 1e-5;

test "a flip survives a turn" {
    const before = Transform{ .position = .{ .x = 1, .y = 2, .z = 0.5 }, .rotation = 0.25, .scale = .{ .x = -1, .y = 2 } };
    const handed = compose(before);
    const after = apply(.rotate, before, handed, turnedBy(handed, 0.5), null);
    try std.testing.expectApproxEqAbs(@as(f32, 0.75), after.rotation, tolerance);
    try std.testing.expectEqual(before.scale, after.scale);
    try std.testing.expectEqual(before.position, after.position);
}

test "a stretch keeps the sign of a flip" {
    const before = Transform{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = 0.3, .scale = .{ .x = -2, .y = 1 } };
    const handed = compose(before);
    var returned = handed;
    // The x axis made half as long again.
    returned[0] *= 1.5;
    returned[1] *= 1.5;
    const after = apply(.scale, before, handed, returned, null);
    try std.testing.expectApproxEqAbs(@as(f32, -3), after.scale.x, tolerance);
    try std.testing.expectApproxEqAbs(@as(f32, 1), after.scale.y, tolerance);
    try std.testing.expectEqual(before.rotation, after.rotation);
}

test "a turn continues past a full circle rather than wrapping" {
    const before = Transform{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = 7 };
    const handed = compose(before);
    const after = apply(.rotate, before, handed, turnedBy(handed, 0.1), null);
    try std.testing.expectApproxEqAbs(@as(f32, 7.1), after.rotation, tolerance);
}

test "a move writes x and y, never depth" {
    const before = Transform{ .position = .{ .x = 1, .y = 1, .z = 0.4 } };
    var returned = compose(before);
    returned[12] = 3;
    returned[13] = -2;
    returned[14] = 99;
    const after = apply(.translate, before, compose(before), returned, null);
    try std.testing.expectEqual(math.Vec3f{ .x = 3, .y = -2, .z = 0.4 }, after.position);
}

test "a move snaps the axes it moved to the grid, and leaves the others" {
    const before = Transform{ .position = .{ .x = 0.3, .y = 0.3, .z = 0 } };
    const handed = compose(before);
    var returned = handed;
    returned[12] = 1.13;
    const after = apply(.translate, before, handed, returned, 0.5);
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

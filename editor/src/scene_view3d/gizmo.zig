//! What a 3D gizmo drag does beyond ImGuizmo's own conventions (`imgui.gizmo.compose3D`/`apply3D`):
//! which handles the editor shows, putting a move on the grid (`snap`), carrying the rest of a selection
//! (`carry`), and writing a drag in the world back relative to the parent (`localize`) — the 2D view's
//! rules (`scene_view2d/gizmo.zig`) in three dimensions, a turn a quaternion.

const std = @import("std");
const engine = @import("egg-9");
const imgui = @import("imgui_integration");
const ViewOptions = @import("../ui/ViewOptions.zig");

const math = engine.math;

/// The handles a 3D view shows for the toolbar's tool (W, E, R): three axes, and for a turn the view's
/// ring too.
pub fn findHandles(tool: ViewOptions.Tool) imgui.gizmo.Operation {
    return switch (tool) {
        .translate => .translate3d,
        .rotate => .rotate3d,
        .scale => .scale3d,
    };
}

/// `after` — a move's answer from `gizmo.apply3D` — with each axis it moved put on the grid of `step`:
/// onto a line the grid draws, not by the step from where the drag began.
pub fn snap(before: math.Transform3D, after: math.Transform3D, step: f32) math.Transform3D {
    var snapped = after;
    inline for (.{ "x", "y", "z" }) |axis| {
        if (@field(after.position, axis) != @field(before.position, axis)) @field(snapped.position, axis) = @round(@field(after.position, axis) / step) * step;
    }
    return snapped;
}

/// What a drag of the primary does to another selected entity: moved by the same amount, or turned and
/// stretched about the primary's position — so a selection moves, turns and scales as one piece. All
/// three are where each is in the world.
pub fn carry(tool: ViewOptions.Tool, primary_before: math.Transform3D, primary_after: math.Transform3D, other: math.Transform3D) math.Transform3D {
    var after = other;
    const pivot = primary_before.position;
    const offset = math.Vector.sub(other.position, pivot);
    switch (tool) {
        .translate => after.position = math.Vector.add(other.position, math.Vector.sub(primary_after.position, primary_before.position)),
        .rotate => {
            // The world turn the primary took, the same for the rest about its position.
            const turn = primary_after.rotation.mul(primary_before.rotation.conjugate()).normalize();
            after.position = math.Vector.add(pivot, turn.rotate(offset));
            after.rotation = turn.mul(other.rotation).normalize();
        },
        .scale => {
            // The stretch is along the primary's own axes: the offset taken into its frame, stretched
            // there and turned back.
            const factor: math.Vec3f = .{
                .x = ratio(primary_after.scale.x, primary_before.scale.x),
                .y = ratio(primary_after.scale.y, primary_before.scale.y),
                .z = ratio(primary_after.scale.z, primary_before.scale.z),
            };
            const local = primary_before.rotation.conjugate().rotate(offset);
            const stretched: math.Vec3f = .{ .x = local.x * factor.x, .y = local.y * factor.y, .z = local.z * factor.z };
            after.position = math.Vector.add(pivot, primary_before.rotation.rotate(stretched));
            after.scale = .{ .x = other.scale.x * factor.x, .y = other.scale.y * factor.y, .z = other.scale.z * factor.z };
        },
    }
    return after;
}

/// What an entity's own transform becomes when a drag moves it from `world_before` to `world_after`:
/// relative to `parent`, its parent's world placement, or the world itself for a root. Only what the
/// drag changed is written — position, turn or scale, each compared in the world — so the rest of
/// `local_before` keeps its exact value rather than gaining a rounding from going to the world and back.
pub fn localize(local_before: math.Transform3D, world_before: math.Transform3D, world_after: math.Transform3D, parent: ?math.Transform3D) math.Transform3D {
    const local_after = if (parent) |above| above.localize(world_after) else world_after;
    var after = local_before;
    if (!std.meta.eql(world_after.position, world_before.position)) after.position = local_after.position;
    if (!std.meta.eql(world_after.rotation, world_before.rotation)) after.rotation = local_after.rotation;
    if (!std.meta.eql(world_after.scale, world_before.scale)) after.scale = local_after.scale;
    return after;
}

fn ratio(after: f32, before: f32) f32 {
    return if (before == 0) 1 else after / before;
}

const tolerance = 1e-5;

fn expectNear(expected: math.Vec3f, actual: math.Vec3f) !void {
    try std.testing.expectApproxEqAbs(expected.x, actual.x, tolerance);
    try std.testing.expectApproxEqAbs(expected.y, actual.y, tolerance);
    try std.testing.expectApproxEqAbs(expected.z, actual.z, tolerance);
}

test "a 3D move snaps each axis it moved to the grid, and leaves the others" {
    const before: math.Transform3D = .{ .position = .{ .x = 0.3, .y = 0.3, .z = 0.3 } };
    var moved = before;
    moved.position.x = 1.13;
    moved.position.z = -0.62;
    const after = snap(before, moved, 0.5);
    try std.testing.expectEqual(math.Vec3f{ .x = 1, .y = 0.3, .z = -0.5 }, after.position);
}

test "the rest of a 3D selection turns about the primary, by the turn it took" {
    const primary: math.Transform3D = .{ .position = .{ .x = 1, .y = 2, .z = 3 }, .rotation = math.Quat.fromAxisAngle(.{ .x = 1, .y = 0, .z = 0 }, 0.4) };
    var turned = primary;
    // A quarter turn about +y, on top of what it had: +x goes to -z.
    turned.rotation = math.Quat.fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, std.math.pi / 2.0).mul(primary.rotation);
    const other: math.Transform3D = .{ .position = .{ .x = 3, .y = 2, .z = 3 }, .rotation = math.Quat.fromAxisAngle(.{ .x = 0, .y = 0, .z = 1 }, 0.2) };
    const after = carry(.rotate, primary, turned, other);
    // Two along +x from the pivot, turned: two along -z.
    try expectNear(.{ .x = 1, .y = 2, .z = 1 }, after.position);
    // Its own turn carried too: its +x, turned by 0.2 about z, then a quarter about y.
    const expected = math.Quat.fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, std.math.pi / 2.0).mul(other.rotation);
    try expectNear(expected.rotate(.{ .x = 1, .y = 0, .z = 0 }), after.rotation.rotate(.{ .x = 1, .y = 0, .z = 0 }));
}

test "the rest of a 3D selection stretches along the primary's axes" {
    // The primary turned a quarter about +y, so its x axis is the world's -z; doubling it doubles the
    // others' distance along world z and their own x scale.
    const primary: math.Transform3D = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = math.Quat.fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, std.math.pi / 2.0) };
    var stretched = primary;
    stretched.scale.x = 2;
    const other: math.Transform3D = .{ .position = .{ .x = 1, .y = 1, .z = 1 }, .scale = .{ .x = -1, .y = 1, .z = 3 } };
    const after = carry(.scale, primary, stretched, other);
    try expectNear(.{ .x = 1, .y = 1, .z = 2 }, after.position);
    try std.testing.expectEqual(math.Vec3f{ .x = -2, .y = 1, .z = 3 }, after.scale);
}

test "a 3D drag of a child writes its own transform, relative to its parent, and only what it changed" {
    // The parent turned a quarter about +y and twice the size: its child 1 along its x is 2 along -z.
    const parent: math.Transform3D = .{ .position = .{ .x = 10, .y = 0, .z = 0 }, .rotation = math.Quat.fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, std.math.pi / 2.0), .scale = .{ .x = 2, .y = 2, .z = 2 } };
    const local: math.Transform3D = .{ .position = .{ .x = 1, .y = 0.25, .z = 0 }, .rotation = math.Quat.fromEuler(.{ .x = 0.1, .y = 0.2, .z = 0.3 }), .scale = .{ .x = 1.5, .y = 1, .z = 0.7 } };
    const world_before = parent.compose(local);
    // Moved 2 along +x in the world: 1 along the parent's +z, at its size.
    var world_after = world_before;
    world_after.position.x += 2;
    const after = localize(local, world_before, world_after, parent);
    try expectNear(.{ .x = 1, .y = 0.25, .z = 1 }, after.position);
    // Untouched, exactly: no rounding through the world and back.
    try std.testing.expectEqual(local.rotation, after.rotation);
    try std.testing.expectEqual(local.scale, after.scale);
    // A root's is the world's, exactly.
    try std.testing.expectEqual(world_after.position, localize(world_before, world_before, world_after, null).position);
}

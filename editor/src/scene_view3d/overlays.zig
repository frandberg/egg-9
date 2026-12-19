//! What the 3D view draws over the scene, worked out before it reaches the UI's draw list: a world
//! segment projected through the camera and cut where it passes the near plane — a hairline at any
//! distance, never a line thrown across the screen by a point behind the eye — a placed box's corners
//! and edges, a circle in the world, and how far apart the ground grid's lines are.

const std = @import("std");
const engine = @import("egg-9");
const math = engine.math;

/// Where the world segment from `a` to `b` lands on a target of `size`, in its pixels from the top-left,
/// through `view_projection`: cut where it passes the near plane, so what is in front of it is drawn
/// and what is behind the eye is not; `null` when all of it is nearer than the camera draws.
pub fn projectSegment(view_projection: math.Mat4f, size: math.Size2Du, a: math.Vec3f, b: math.Vec3f) ?[2]math.Vec2f {
    var clip_a = toClip(view_projection, a);
    var clip_b = toClip(view_projection, b);
    // Depth runs from 0 at the near plane: in front of it is z ≥ 0.
    if (clip_a[2] < 0 and clip_b[2] < 0) return null;
    if (clip_a[2] < 0) clip_a = cut(clip_a, clip_b) else if (clip_b[2] < 0) clip_b = cut(clip_b, clip_a);
    return .{ toPixel(clip_a, size), toPixel(clip_b, size) };
}

fn toClip(view_projection: math.Mat4f, point: math.Vec3f) @Vector(4, f32) {
    const m = view_projection;
    return m[0] * @as(@Vector(4, f32), @splat(point.x)) + m[1] * @as(@Vector(4, f32), @splat(point.y)) + m[2] * @as(@Vector(4, f32), @splat(point.z)) + m[3];
}

/// The point between `behind` and `front`, in clip space, where depth is 0.
fn cut(behind: @Vector(4, f32), front: @Vector(4, f32)) @Vector(4, f32) {
    const t = behind[2] / (behind[2] - front[2]);
    return behind + (front - behind) * @as(@Vector(4, f32), @splat(t));
}

fn toPixel(clip: @Vector(4, f32), size: math.Size2Du) math.Vec2f {
    return .{
        .x = (clip[0] / clip[3] + 1) * 0.5 * @as(f32, @floatFromInt(size.width)),
        .y = (clip[1] / clip[3] + 1) * 0.5 * @as(f32, @floatFromInt(size.height)),
    };
}

/// The eight corners of `bounds` placed by `placement`: the near face's (least z) bottom-left,
/// bottom-right, top-right and top-left, then the far face's — `Camera.frustumCorners`' order, so one
/// list of edges (`box_edges`) draws either.
pub fn placeBox(bounds: math.AABB3f, placement: math.Mat4f) [8]math.Vec3f {
    var corners: [8]math.Vec3f = undefined;
    const signs = [4][2]bool{ .{ false, false }, .{ true, false }, .{ true, true }, .{ false, true } };
    for (0..2) |face| for (signs, 0..) |sign, at| {
        const local: @Vector(4, f32) = .{
            if (sign[0]) bounds.max.x else bounds.min.x,
            if (sign[1]) bounds.max.y else bounds.min.y,
            if (face == 1) bounds.max.z else bounds.min.z,
            1,
        };
        const placed = placement[0] * @as(@Vector(4, f32), @splat(local[0])) + placement[1] * @as(@Vector(4, f32), @splat(local[1])) + placement[2] * @as(@Vector(4, f32), @splat(local[2])) + placement[3];
        corners[face * 4 + at] = .{ .x = placed[0], .y = placed[1], .z = placed[2] };
    };
    return corners;
}

/// A box's twelve edges, as pairs of `placeBox`'s — or `Camera.frustumCorners`' — corners: round the
/// near face, round the far face, and the four between.
pub const box_edges = [12][2]u3{
    .{ 0, 1 }, .{ 1, 2 }, .{ 2, 3 }, .{ 3, 0 },
    .{ 4, 5 }, .{ 5, 6 }, .{ 6, 7 }, .{ 7, 4 },
    .{ 0, 4 }, .{ 1, 5 }, .{ 2, 6 }, .{ 3, 7 },
};

/// How many points a circle in the world is traced through (`traceCircle`).
pub const circle_sides = 32;

/// A circle round `center` of `radius`, in the plane of the unit axes `u` and `v`, as `circle_sides`
/// points evenly round it from `center + radius · u` toward `v`: what the view outlines a reach by,
/// each point joined to the next and the last to the first.
pub fn traceCircle(center: math.Vec3f, radius: f32, u: math.Vec3f, v: math.Vec3f) [circle_sides]math.Vec3f {
    var points: [circle_sides]math.Vec3f = undefined;
    for (&points, 0..) |*point, index| {
        const angle = std.math.tau * @as(f32, @floatFromInt(index)) / circle_sides;
        const spoke = math.Vector.add(math.Vector.mulScalar(u, radius * @cos(angle)), math.Vector.mulScalar(v, radius * @sin(angle)));
        point.* = math.Vector.add(center, spoke);
    }
    return points;
}

/// How far apart the ground grid's lines are for an eye `height` above it: the snapping step doubled
/// until about thirty-two lines span the height, so the lines stay a few pixels apart as the view rises,
/// and every line shown is one a move can land on.
pub fn findGridGap(step: f32, height: f32) f32 {
    var gap = step;
    const wanted = @abs(height) / 32;
    while (gap < wanted) gap *= 2;
    return gap;
}

const testing = std.testing;

/// A camera 10 back from the origin, looking along +z, its near plane 0.5 ahead.
fn testView() math.Mat4f {
    const camera: engine.camera.Camera = .{ .perspective = .init(.{ .projection = .{ .fov_y = std.math.pi / 2.0, .near = 0.5 }, .transform = .{ .position = .{ .x = 0, .y = 0, .z = -10 } } }) };
    return camera.viewProjectionMatrix(.{ .width = 200, .height = 200 });
}

test "a segment in front of the camera projects whole, and one behind it not at all" {
    const size: math.Size2Du = .{ .width = 200, .height = 200 };
    const view = testView();
    // The origin is the center of the target; with a field of view of a quarter turn, a point 10 to the
    // right at the origin's depth is at the right edge.
    const ends = projectSegment(view, size, .{ .x = 0, .y = 0, .z = 0 }, .{ .x = 10, .y = 0, .z = 0 }).?;
    try testing.expectApproxEqAbs(@as(f32, 100), ends[0].x, 1e-3);
    try testing.expectApproxEqAbs(@as(f32, 200), ends[1].x, 1e-3);
    try testing.expectApproxEqAbs(@as(f32, 100), ends[1].y, 1e-3);
    try testing.expectEqual(@as(?[2]math.Vec2f, null), projectSegment(view, size, .{ .x = 0, .y = 0, .z = -12 }, .{ .x = 3, .y = 1, .z = -20 }));
}

test "a segment passing the near plane is cut where it passes it, its front end kept" {
    const size: math.Size2Du = .{ .width = 200, .height = 200 };
    const view = testView();
    // From 2 to the right of the eye, behind it, to 2 to the right at the origin: cut at the near plane,
    // 0.5 ahead of the eye — 2 to the right at a depth of 0.5 is far off the right edge.
    const ends = projectSegment(view, size, .{ .x = 2, .y = 0, .z = -11 }, .{ .x = 2, .y = 0, .z = 0 }).?;
    try testing.expectApproxEqAbs(@as(f32, 120), ends[1].x, 1e-3);
    // The near plane at 0.5 shows ±0.5: x = 2 there is at 100 + 100 · 2 / 0.5.
    try testing.expectApproxEqAbs(@as(f32, 500), ends[0].x, 1e-2);
    // Either way round.
    const reversed = projectSegment(view, size, .{ .x = 2, .y = 0, .z = 0 }, .{ .x = 2, .y = 0, .z = -11 }).?;
    try testing.expectApproxEqAbs(@as(f32, 500), reversed[1].x, 1e-2);
}

test "a placed box's corners are its bounds carried by its placement, in the frustum's order" {
    const placement = (math.Transform3D{ .position = .{ .x = 5, .y = 0, .z = 0 }, .scale = .{ .x = 2, .y = 1, .z = 1 } }).mat4();
    const corners = placeBox(.{ .min = .{ .x = -1, .y = -1, .z = -1 }, .max = .{ .x = 1, .y = 1, .z = 1 } }, placement);
    try testing.expectEqual(math.Vec3f{ .x = 3, .y = -1, .z = -1 }, corners[0]);
    try testing.expectEqual(math.Vec3f{ .x = 7, .y = 1, .z = -1 }, corners[2]);
    try testing.expectEqual(math.Vec3f{ .x = 3, .y = 1, .z = 1 }, corners[7]);
    // Every edge joins two corners one axis apart.
    for (box_edges) |edge| {
        const a = corners[edge[0]];
        const b = corners[edge[1]];
        var differ: u8 = 0;
        if (a.x != b.x) differ += 1;
        if (a.y != b.y) differ += 1;
        if (a.z != b.z) differ += 1;
        try testing.expectEqual(@as(u8, 1), differ);
    }
}

test "the grid's lines spread by doubling as the eye rises, from the snapping step" {
    try testing.expectEqual(@as(f32, 0.5), findGridGap(0.5, 4));
    try testing.expectEqual(@as(f32, 1), findGridGap(0.5, 32));
    try testing.expectEqual(@as(f32, 8), findGridGap(0.5, 200));
    // Below the ground as above it.
    try testing.expectEqual(@as(f32, 8), findGridGap(0.5, -200));
}

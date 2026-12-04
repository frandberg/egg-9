//! View space to clip space, for Vulkan's clip space: x right, y negated so view +y is up on screen,
//! depth 0 at `near` and 1 at `far`. View space looks along +z, the engine's left-handed forward.

const std = @import("std");
const Matrix = @import("matrix.zig");
const Vector = @import("vector.zig");

const Mat4f = Matrix.Mat(4, 4, f32);

/// The box from `left` to `right`, `bottom` to `top` and `near` to `far` onto clip space, unchanged by
/// distance: what an orthographic camera shows.
pub fn makeOrthographic(left: f32, right: f32, bottom: f32, top: f32, near: f32, far: f32) Mat4f {
    const width = right - left;
    const height = top - bottom;
    const depth = far - near;

    // Y is negated so world +y is *up* on screen, which is what `bottom`/`top` imply. Vulkan's NDC
    // has +y pointing down, so passing y through unchanged would render the axis inverted.
    return .{
        .{ 2.0 / width, 0.0, 0.0, 0.0 },
        .{ 0.0, -2.0 / height, 0.0, 0.0 },
        .{ 0.0, 0.0, 1.0 / depth, 0.0 },
        .{ -(right + left) / width, (top + bottom) / height, -near / depth, 1.0 },
    };
}

/// The view's frustum onto clip space: `fov_y` radians from the bottom of the view to its top, a view
/// `aspect` times as wide as it is high, depth from `near` to `far`, both ahead of the eye. What a
/// perspective camera shows: x and y divided by the distance ahead, `w`.
pub fn makePerspective(fov_y: f32, aspect: f32, near: f32, far: f32) Mat4f {
    const focal = 1 / @tan(fov_y / 2);
    const a = far / (far - near);
    return .{
        .{ focal / aspect, 0, 0, 0 },
        .{ 0, -focal, 0, 0 },
        .{ 0, 0, a, 1 },
        .{ 0, 0, -near * a, 0 },
    };
}

const tolerance = 1e-5;

/// A view-space point through `m`, divided by its `w`.
fn project(m: Mat4f, x: f32, y: f32, z: f32) Vector.Vec3(f32) {
    const clip = Matrix.mulVec(m, Vector.Vec4(f32){ .x = x, .y = y, .z = z, .w = 1 });
    return .{ .x = clip.x / clip.w, .y = clip.y / clip.w, .z = clip.z / clip.w };
}

test "an orthographic box lands on clip space's: left and right at ±1, top at -1, near and far at 0 and 1" {
    const m = makeOrthographic(-2, 6, -1, 3, 0.5, 4.5);
    try std.testing.expectApproxEqAbs(@as(f32, -1), project(m, -2, 0, 1).x, tolerance);
    try std.testing.expectApproxEqAbs(@as(f32, 1), project(m, 6, 0, 1).x, tolerance);
    try std.testing.expectApproxEqAbs(@as(f32, -1), project(m, 0, 3, 1).y, tolerance);
    try std.testing.expectApproxEqAbs(@as(f32, 1), project(m, 0, -1, 1).y, tolerance);
    try std.testing.expectApproxEqAbs(@as(f32, 0), project(m, 0, 0, 0.5).z, tolerance);
    try std.testing.expectApproxEqAbs(@as(f32, 1), project(m, 0, 0, 4.5).z, tolerance);
}

test "a perspective frustum: near and far at depth 0 and 1, the view's edges at ±1, wider with distance" {
    const fov_y: f32 = std.math.degreesToRadians(60.0);
    const aspect: f32 = 2;
    const m = makePerspective(fov_y, aspect, 0.1, 100);
    try std.testing.expectApproxEqAbs(@as(f32, 0), project(m, 0, 0, 0.1).z, tolerance);
    try std.testing.expectApproxEqAbs(@as(f32, 1), project(m, 0, 0, 100).z, 1e-4);
    // At a distance d the view's top is d·tan(fov_y / 2) up, and its right edge `aspect` times that.
    for ([_]f32{ 1, 7.5 }) |distance| {
        const half_height = distance * @tan(fov_y / 2);
        const top = project(m, 0, half_height, distance);
        try std.testing.expectApproxEqAbs(@as(f32, -1), top.y, tolerance);
        try std.testing.expectApproxEqAbs(@as(f32, 1), project(m, half_height * aspect, 0, distance).x, tolerance);
        try std.testing.expectApproxEqAbs(@as(f32, 1), project(m, 0, -half_height, distance).y, tolerance);
    }
    // Straight ahead is the view's center at any distance.
    try std.testing.expectApproxEqAbs(@as(f32, 0), project(m, 0, 0, 30).x, tolerance);
}

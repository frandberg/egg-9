//! Culling against the camera's view-projection matrix: whether something drawn could reach the
//! target, decided in clip space from the matrix alone, so it holds for whatever kind of camera made
//! the matrix. What the sprite pass and the light pass cull by.

const math = @import("math");

/// Whether the parallelogram centred on `centre` and spanned by `x_axis` and `y_axis` — its corners
/// `centre ± x_axis/2 ± y_axis/2`, all at `centre.z` — may be on screen through `view_projection`:
/// false only when it is wholly outside one side of the clip volume — left, right, top, bottom,
/// before the near plane or past the far one, in clip space, where the device clips. So it never
/// drops something on screen, and keeps something off it only when no single side separates them (a
/// shape past a corner of the view). A quad's placement is one (`SpritePass.Affine`).
pub fn isVisible(view_projection: math.Mat4f, centre: math.Vec3f, x_axis: math.Vec2f, y_axis: math.Vec2f) bool {
    const m = view_projection;
    // In clip space: the centre, and each axis as a direction.
    const at = m[0] * splat(centre.x) + m[1] * splat(centre.y) + m[2] * splat(centre.z) + m[3];
    const along_x = m[0] * splat(x_axis.x) + m[1] * splat(x_axis.y);
    const along_y = m[0] * splat(y_axis.x) + m[1] * splat(y_axis.y);
    // How far inside each side the parallelogram's most inside corner is: the centre's, plus half of
    // each axis taken toward the inside.
    const deepest = sides(at) + (@abs(sides(along_x)) + @abs(sides(along_y))) * @as(Sides, @splat(0.5));
    return @reduce(.And, deepest >= @as(Sides, @splat(0)));
}

/// A clip-space point's distance inside each side, in units of its `w`: `w + x`, `w - x`, `w + y`,
/// `w - y`, `z` and `w - z` — Vulkan's depth running from 0 at the near plane to `w` at the far — and
/// two lanes of padding, always inside.
const Sides = @Vector(8, f32);

fn sides(clip: @Vector(4, f32)) Sides {
    const w = clip[3];
    return .{ w + clip[0], w - clip[0], w + clip[1], w - clip[1], clip[2], w - clip[2], 0, 0 };
}

fn splat(value: f32) @Vector(4, f32) {
    return @splat(value);
}

const std = @import("std");

/// Whether a square of half-size `half` at `(x, y)`, depth `z`, may be seen through `matrix`.
fn isSquareVisible(matrix: math.Mat4f, x: f32, y: f32, z: f32, half: f32) bool {
    return isVisible(matrix, .{ .x = x, .y = y, .z = z }, .{ .x = 2 * half, .y = 0 }, .{ .x = 0, .y = 2 * half });
}

/// A 2x2 view of the plane at the origin: clip space is the world, depth `z` itself.
const flat: math.Mat4f = .{ .{ 1, 0, 0, 0 }, .{ 0, 1, 0, 0 }, .{ 0, 0, 1, 0 }, .{ 0, 0, 0, 1 } };

test "a shape is kept while any part of it is in the view, and dropped past any one side" {
    try std.testing.expect(isSquareVisible(flat, 0, 0, 0.5, 0.5));
    // Straddling the right edge: its centre is outside, its left half inside.
    try std.testing.expect(isSquareVisible(flat, 1.4, 0, 0.5, 0.5));
    try std.testing.expect(!isSquareVisible(flat, 1.6, 0, 0.5, 0.5));
    try std.testing.expect(!isSquareVisible(flat, -1.6, 0, 0.5, 0.5));
    try std.testing.expect(!isSquareVisible(flat, 0, 1.6, 0.5, 0.5));
    try std.testing.expect(!isSquareVisible(flat, 0, -1.6, 0.5, 0.5));
    // Before the near plane and past the far one, which the device would clip away.
    try std.testing.expect(!isSquareVisible(flat, 0, 0, -0.5, 0.5));
    try std.testing.expect(!isSquareVisible(flat, 0, 0, 1.5, 0.5));
}

test "a turned shape is kept by its corner, and dropped once wholly past a side" {
    // A diamond, its corners 0.7 from its centre along the axes.
    const x_axis: math.Vec2f = .{ .x = 0.7, .y = 0.7 };
    const y_axis: math.Vec2f = .{ .x = -0.7, .y = 0.7 };
    // Its left corner at x = 0.9, inside, though its box's centre and most of it are past the edge.
    try std.testing.expect(isVisible(flat, .{ .x = 1.6, .y = 0, .z = 0.5 }, x_axis, y_axis));
    // Its left corner at x = 1.1: past the edge, as is all of it.
    try std.testing.expect(!isVisible(flat, .{ .x = 1.8, .y = 0, .z = 0.5 }, x_axis, y_axis));
    // Past the view's corner, off screen, yet on no one side wholly: kept, the conservative way.
    try std.testing.expect(isVisible(flat, .{ .x = 1.6, .y = 1.6, .z = 0.5 }, x_axis, y_axis));
}

test "through a perspective matrix, the view widens with distance and nothing behind the eye is kept" {
    // The eye a unit before the plane z = 0, looking toward +z, as the engine's depth runs: x and y
    // divided by the distance from the eye, `z + 1`, which is `w`; depth from `near` to `far`.
    const near: f32 = 0.5;
    const far: f32 = 10;
    const a = far / (far - near);
    const b = -far * near / (far - near);
    const perspective: math.Mat4f = .{ .{ 1, 0, 0, 0 }, .{ 0, 1, 0, 0 }, .{ 0, 0, a, 1 }, .{ 0, 0, a + b, 1 } };

    // On the plane z = 0 the view is the same 2x2 square as `flat`'s.
    try std.testing.expect(!isSquareVisible(perspective, 2.5, 0, 0, 0.5));
    // Three units farther the view is four times as wide, so the same place is in it: a test of the
    // rectangle at the plane would drop it.
    try std.testing.expect(isSquareVisible(perspective, 2.5, 0, 3, 0.5));
    try std.testing.expect(!isSquareVisible(perspective, 5, 0, 3, 0.5));
    // Behind the eye.
    try std.testing.expect(!isSquareVisible(perspective, 0, 0, -3, 0.5));
}

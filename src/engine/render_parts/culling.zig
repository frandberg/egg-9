//! Culling against the camera's view-projection matrix: whether something drawn could reach the
//! target, decided in clip space from the matrix alone, so it holds for whatever kind of camera made
//! the matrix. What the 2D renderer's sprite and light passes cull by, and a 3D renderer's meshes.

const math = @import("math");

/// Whether the parallelogram centered on `center` and spanned by `x_axis` and `y_axis` — its corners
/// `center ± x_axis/2 ± y_axis/2`, all at `center.z` — may be on screen through `view_projection`:
/// false only when it is wholly outside one side of the clip volume — left, right, top, bottom,
/// before the near plane or past the far one, in clip space, where the device clips. So it never
/// drops something on screen, and keeps something off it only when no single side separates them (a
/// shape past a corner of the view). A quad's placement is one (`SpritePass.Affine`).
pub fn isVisible(view_projection: math.Mat4f, center: math.Vec3f, x_axis: math.Vec2f, y_axis: math.Vec2f) bool {
    const no_depth: math.Vec3f = .{ .x = 0, .y = 0, .z = 0 };
    return isBoxVisible(view_projection, center, .{ .{ .x = x_axis.x, .y = x_axis.y, .z = 0 }, .{ .x = y_axis.x, .y = y_axis.y, .z = 0 }, no_depth });
}

/// Whether the parallelepiped centered on `center` and spanned by `axes` — its corners `center ±
/// axes[0]/2 ± axes[1]/2 ± axes[2]/2`, a box turned and stretched as its placement is — may be on
/// screen through `view_projection`: false only when it is wholly outside one side of the clip volume,
/// as `isVisible` decides for a flat one. A mesh's bounds under its placement are one.
pub fn isBoxVisible(view_projection: math.Mat4f, center: math.Vec3f, axes: [3]math.Vec3f) bool {
    const m = view_projection;
    // In clip space: the center, and each axis as a direction. A side's test is linear in clip space,
    // so the box's most inside corner along it is the center's, plus half of each axis toward the
    // inside — exact through a perspective matrix too, whatever lies behind the eye.
    const at = m[0] * splat(center.x) + m[1] * splat(center.y) + m[2] * splat(center.z) + m[3];
    var reach: Sides = @splat(0);
    for (axes) |axis| reach += @abs(sides(m[0] * splat(axis.x) + m[1] * splat(axis.y) + m[2] * splat(axis.z)));
    const deepest = sides(at) + reach * @as(Sides, @splat(0.5));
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
    // Straddling the right edge: its center is outside, its left half inside.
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
    // A diamond, its corners 0.7 from its center along the axes.
    const x_axis: math.Vec2f = .{ .x = 0.7, .y = 0.7 };
    const y_axis: math.Vec2f = .{ .x = -0.7, .y = 0.7 };
    // Its left corner at x = 0.9, inside, though its box's center and most of it are past the edge.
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

/// A perspective view from the origin looking along +z, a quarter turn wide: depth from 0.5 to 10.
fn testPerspective() math.Mat4f {
    return math.makePerspective(std.math.pi / 2.0, 1, 0.5, 10);
}

/// An axis-aligned cube of half-size `half` at `center`.
fn isCubeVisible(matrix: math.Mat4f, center: math.Vec3f, half: f32) bool {
    return isBoxVisible(matrix, center, .{ .{ .x = 2 * half, .y = 0, .z = 0 }, .{ .x = 0, .y = 2 * half, .z = 0 }, .{ .x = 0, .y = 0, .z = 2 * half } });
}

test "a box is kept by a corner in view, and dropped once wholly past a side, behind the eye or past the far plane" {
    const view = testPerspective();
    // The right edge is the plane x = z. A cube from x 5.5 to 7.5 and z 4 to 6 has its corner (5.5, 6)
    // inside it; from x 6.5 to 8.5, every corner is past it, the farthest edge reaching x 6.
    try std.testing.expect(isCubeVisible(view, .{ .x = 6.5, .y = 0, .z = 5 }, 1));
    try std.testing.expect(!isCubeVisible(view, .{ .x = 7.5, .y = 0, .z = 5 }, 1));
    // Behind the eye, and wholly past the far plane.
    try std.testing.expect(!isCubeVisible(view, .{ .x = 0, .y = 0, .z = -3 }, 1));
    try std.testing.expect(!isCubeVisible(view, .{ .x = 0, .y = 0, .z = 12 }, 1));
    // Straddling the near plane, half in front of it.
    try std.testing.expect(isCubeVisible(view, .{ .x = 0, .y = 0, .z = 0.4 }, 0.5));
    // Its depth matters: a flat square at z = 4 and x = 6.5 is out, but a box reaching back to z = 8
    // from there is in, where the view is eight wide.
    try std.testing.expect(!isSquareVisible(view, 6.5, 0, 4, 0.5));
    try std.testing.expect(isBoxVisible(view, .{ .x = 6.5, .y = 0, .z = 6 }, .{ .{ .x = 1, .y = 0, .z = 0 }, .{ .x = 0, .y = 1, .z = 0 }, .{ .x = 0, .y = 0, .z = 4 } }));
}

test "a box's turn is part of its test" {
    const view = testPerspective();
    // Against the right edge, the plane x = z, an axis-aligned cube of half-size 1 reaches √2 toward
    // it — its corner points across — and one turned an eighth of a turn about y only 1, a face square
    // to it. A center 1.2 from the plane keeps the first and drops the second.
    const s: f32 = @sqrt(0.5);
    const turned = [3]math.Vec3f{ .{ .x = 2 * s, .y = 0, .z = -2 * s }, .{ .x = 0, .y = 2, .z = 0 }, .{ .x = 2 * s, .y = 0, .z = 2 * s } };
    const center: math.Vec3f = .{ .x = 5 + 1.2 * @sqrt(@as(f32, 2)), .y = 0, .z = 5 };
    try std.testing.expect(isCubeVisible(view, center, 1));
    try std.testing.expect(!isBoxVisible(view, center, turned));
}

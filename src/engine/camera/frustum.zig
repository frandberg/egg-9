//! The rectangles a view shows at a distance: what every camera kind's `frustumCorners` places.

const math = @import("math");

/// The rectangle `distance` ahead in a view placed by `world_matrix`, `half_width` by `half_height`
/// about its axes, into `out`: bottom-left, bottom-right, top-right, top-left. Every kind's corners
/// are its view's axes this way, an orthographic camera's scaled by its transform.
pub fn placeRectangle(world_matrix: math.Mat4f, distance: f32, half_width: f32, half_height: f32, out: *[4]math.Vec3f) void {
    const m = world_matrix;
    const signs = [4][2]f32{ .{ -1, -1 }, .{ 1, -1 }, .{ 1, 1 }, .{ -1, 1 } };
    for (out, signs) |*corner, sign| {
        const across = sign[0] * half_width;
        const up = sign[1] * half_height;
        corner.* = .{
            .x = m[3][0] + m[2][0] * distance + m[0][0] * across + m[1][0] * up,
            .y = m[3][1] + m[2][1] * distance + m[0][1] * across + m[1][1] * up,
            .z = m[3][2] + m[2][2] * distance + m[0][2] * across + m[1][2] * up,
        };
    }
}

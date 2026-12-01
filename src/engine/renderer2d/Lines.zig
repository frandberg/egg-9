//! Lines drawn through a `Renderer2D` — a path, a trajectory, a debug view — at one width and depth:
//! `renderer.lines(.{})`, then `line`, `polyline` and `arrow` in a colour each, for the frame being
//! recorded.
//!
//! Each line is a solid quad stretched to its length and turned to its angle, so it is sorted, culled
//! and blended with the frame's sprites. Lines are unlit: they keep their colour in a lit scene.
//! **Widths are world units**, so a line thickens as the camera zooms in.
//!
//! **The drawer physics declares**: `polyline` and `arrow` are what `physics2d.Simulation.debugDraw` calls,
//! so a world's debug view is `world.debugDraw(contacts, renderer.lines(.{}), .{})`.

const std = @import("std");
const math = @import("math");
const Renderer2D = @import("Renderer2D.zig");

const Vec2f = math.Vec2f;

const Lines = @This();

renderer: *Renderer2D,
style: Style,

pub const Style = struct {
    /// The line's width, in world units.
    width: f32 = 0.05,
    /// The lines' depth. 0 is the nearest a camera sees, so a line is over the scene by default.
    z: f32 = 0,
};

/// A line from `from` to `to`, in world units, ending square at each end.
pub fn drawLine(self: Lines, from: Vec2f, to: Vec2f, color: math.Color) std.mem.Allocator.Error!void {
    try self.renderer.draw(lineQuad(from, to, self.style, color));
}

/// Lines through `points` in order, back to the first when `closed`. Each segment runs half the width
/// past its ends, so corners meet square rather than notched.
pub fn drawPolyline(self: Lines, points: []const Vec2f, closed: bool, color: math.Color) std.mem.Allocator.Error!void {
    if (points.len < 2) return;
    const segments = if (closed) points.len else points.len - 1;
    for (0..segments) |index| {
        const from = points[index];
        const to = points[(index + 1) % points.len];
        const length = std.math.hypot(to.x - from.x, to.y - from.y);
        if (length == 0) continue;
        const extend = Vec2f{ .x = (to.x - from.x) / length * self.style.width / 2, .y = (to.y - from.y) / length * self.style.width / 2 };
        try self.drawLine(.{ .x = from.x - extend.x, .y = from.y - extend.y }, .{ .x = to.x + extend.x, .y = to.y + extend.y }, color);
    }
}

/// A line from `from` to `to` with a head at `to`: two strokes back from the tip at 30° either side,
/// a quarter of the arrow long.
pub fn drawArrow(self: Lines, from: Vec2f, to: Vec2f, color: math.Color) std.mem.Allocator.Error!void {
    try self.drawLine(from, to, color);
    const back = Vec2f{ .x = (from.x - to.x) / 4, .y = (from.y - to.y) / 4 };
    for ([_]f32{ std.math.pi / 6.0, -std.math.pi / 6.0 }) |angle| {
        const stroke = math.rotate(back, angle);
        try self.drawLine(to, .{ .x = to.x + stroke.x, .y = to.y + stroke.y }, color);
    }
}

/// The quad that draws a line from `from` to `to`: centred between them, as long as the line and as
/// wide as the style, turned to the line's angle.
fn lineQuad(from: Vec2f, to: Vec2f, style: Style, color: math.Color) Renderer2D.Quad {
    const dx = to.x - from.x;
    const dy = to.y - from.y;
    return .{
        .transform = .{
            .position = .{ .x = (from.x + to.x) / 2, .y = (from.y + to.y) / 2, .z = style.z },
            .scale = .{ .x = std.math.hypot(dx, dy), .y = style.width },
            .rotation = std.math.atan2(dy, dx),
        },
        .texture = null,
        .tint = color,
        // A debug view is read, not seen in the scene's light: it stays its colour at dusk.
        .unlit = true,
    };
}

test "a line's quad is centred between its ends, as long as the line, at its angle" {
    const quad = lineQuad(.{ .x = 1, .y = 1 }, .{ .x = 4, .y = 5 }, .{ .width = 0.1, .z = 0.2 }, .white);
    try std.testing.expectEqual(@as(f32, 2.5), quad.transform.position.x);
    try std.testing.expectEqual(@as(f32, 3), quad.transform.position.y);
    try std.testing.expectEqual(@as(f32, 0.2), quad.transform.position.z);
    try std.testing.expectEqual(@as(f32, 5), quad.transform.scale.x);
    try std.testing.expectEqual(@as(f32, 0.1), quad.transform.scale.y);
    // atan2(4, 3), so the quad's local +x runs from `from` to `to`.
    try std.testing.expectApproxEqAbs(@as(f32, 0.9272952), quad.transform.rotation, 1e-6);
    try std.testing.expectEqual(@as(?@TypeOf(quad.texture.?), null), quad.texture);
    // Its ends are where the quad's local ±x/2 lands.
    const end = quad.transform.apply(.{ .x = 0.5, .y = 0 });
    try std.testing.expectApproxEqAbs(@as(f32, 4), end.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 5), end.y, 1e-5);
}

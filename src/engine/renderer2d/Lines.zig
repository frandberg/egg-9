//! Lines drawn through a `Renderer2D` — a path, a trajectory, a debug view — at one width and depth:
//! `renderer.lines(.{})`, then `line`, `polyline` and `arrow` in a colour each.
//!
//! **Quads, not a pipeline of their own.** A line is a quad stretched to its length, turned to its
//! angle and drawn with no texture (`Quad.texture = null`), so it is sorted, culled and blended with
//! the frame's sprites and costs nothing to set up. A line list with its own pipeline would be thinner
//! on the GPU and a second renderer to keep.
//!
//! **Widths are world units**, so a line thickens as the camera zooms in: right for what an app shows
//! at its own zoom, wrong for an editor's outline, which must stay a hairline at any zoom — the editor
//! draws those on its UI's draw list instead, from the same shapes.
//!
//! **What physics draws its debug view through** (`physics.World.debugDraw`): `polyline` and `arrow`
//! are the drawer physics declares, so a world is drawn with `world.debugDraw(contacts,
//! renderer.lines(.{}), .{})` and neither system imports the other (root `CLAUDE.md`, Structure).

const std = @import("std");
const math = @import("math");
const Renderer2D = @import("Renderer2D.zig");

const Vec2f = math.Vec2f;

const Lines = @This();

renderer: *Renderer2D,
style: Style,

pub const Style = struct {
    /// World units.
    width: f32 = 0.05,
    /// 0 is the nearest depth a camera sees, so a line is over the scene by default.
    z: f32 = 0,
};

pub fn line(self: Lines, from: Vec2f, to: Vec2f, color: math.Color) !void {
    try self.renderer.draw(lineQuad(from, to, self.style, color));
}

/// Lines through `points` in order, back to the first when `closed`. Each segment runs half the width
/// past its ends, so corners meet square rather than notched.
pub fn polyline(self: Lines, points: []const Vec2f, closed: bool, color: math.Color) !void {
    if (points.len < 2) return;
    const segments = if (closed) points.len else points.len - 1;
    for (0..segments) |index| {
        const from = points[index];
        const to = points[(index + 1) % points.len];
        const length = std.math.hypot(to.x - from.x, to.y - from.y);
        if (length == 0) continue;
        const extend = Vec2f{ .x = (to.x - from.x) / length * self.style.width / 2, .y = (to.y - from.y) / length * self.style.width / 2 };
        try self.line(.{ .x = from.x - extend.x, .y = from.y - extend.y }, .{ .x = to.x + extend.x, .y = to.y + extend.y }, color);
    }
}

/// A line from `from` to `to` with a head at `to`: two strokes back from the tip at 30° either side,
/// a quarter of the arrow long.
pub fn arrow(self: Lines, from: Vec2f, to: Vec2f, color: math.Color) !void {
    try self.line(from, to, color);
    const back = Vec2f{ .x = (from.x - to.x) / 4, .y = (from.y - to.y) / 4 };
    for ([_]f32{ std.math.pi / 6.0, -std.math.pi / 6.0 }) |angle| {
        const stroke = math.rotate(back, angle);
        try self.line(to, .{ .x = to.x + stroke.x, .y = to.y + stroke.y }, color);
    }
}

/// The quad that draws a line from `from` to `to`: centred between them, as long as the line and as
/// wide as the style, turned to the line's angle.
fn lineQuad(from: Vec2f, to: Vec2f, style: Style, color: math.Color) Renderer2D.Quad {
    const dx = to.x - from.x;
    const dy = to.y - from.y;
    return .{
        .transform = .{
            .translation = .{ .x = (from.x + to.x) / 2, .y = (from.y + to.y) / 2, .z = style.z },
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
    try std.testing.expectEqual(@as(f32, 2.5), quad.transform.translation.x);
    try std.testing.expectEqual(@as(f32, 3), quad.transform.translation.y);
    try std.testing.expectEqual(@as(f32, 0.2), quad.transform.translation.z);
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

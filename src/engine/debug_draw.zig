//! Lines and shapes for seeing what a game is doing — its colliders, its contacts, a path — drawn
//! through `Renderer2D` as solid quads, in world units, at a depth.
//!
//! **Through the renderer, not a pipeline of its own.** A line is a quad stretched to its length,
//! turned to its angle and drawn with no texture (`Quad.texture = null`), so it is sorted, culled and
//! blended with the frame's sprites and costs nothing to set up. A line list with its own pipeline
//! would be thinner on the GPU and a second renderer to keep. A game drew this by hand before: a white
//! texel from its atlas stretched into a bar, and its sprites re-tinted and tinted back every update.
//!
//! **Widths are world units**, so a line thickens as the camera zooms in. Right for a game's debug view,
//! seen at the game's own zoom; wrong for an editor, whose outlines must stay a hairline at any zoom —
//! which is why the editor draws colliders on its UI's draw list from the same shapes
//! (`physics.Placed.outline`) instead.

const std = @import("std");
const math = @import("math");
const Renderer2D = @import("renderer2d/Renderer2D.zig");
const physics = @import("physics/physics.zig");

const Vec2f = math.Vec2f;

/// How a line is drawn.
pub const Pen = struct {
    color: math.Color,
    /// World units.
    width: f32 = 0.05,
    /// 0 is the nearest depth a camera sees, so a debug line is over the game by default.
    z: f32 = 0,
};

/// The quad that draws a line from `from` to `to`: centred between them, as long as the line and as
/// wide as the pen, turned to the line's angle.
pub fn lineQuad(from: Vec2f, to: Vec2f, pen: Pen) Renderer2D.Quad {
    const dx = to.x - from.x;
    const dy = to.y - from.y;
    return .{
        .transform = .{
            .translation = .{ .x = (from.x + to.x) / 2, .y = (from.y + to.y) / 2, .z = pen.z },
            .scale = .{ .x = std.math.hypot(dx, dy), .y = pen.width },
            .rotation = std.math.atan2(dy, dx),
        },
        .texture = null,
        .tint = pen.color,
    };
}

pub fn line(renderer: *Renderer2D, from: Vec2f, to: Vec2f, pen: Pen) !void {
    try renderer.draw(lineQuad(from, to, pen));
}

/// Lines through `points` in order, back to the first when `closed`. Each segment runs half the pen's
/// width past its ends, so corners meet square rather than notched.
pub fn polyline(renderer: *Renderer2D, points: []const Vec2f, closed: bool, pen: Pen) !void {
    if (points.len < 2) return;
    const segments = if (closed) points.len else points.len - 1;
    for (0..segments) |index| {
        const from = points[index];
        const to = points[(index + 1) % points.len];
        const length = std.math.hypot(to.x - from.x, to.y - from.y);
        if (length == 0) continue;
        const extend = Vec2f{ .x = (to.x - from.x) / length * pen.width / 2, .y = (to.y - from.y) / length * pen.width / 2 };
        try line(renderer, .{ .x = from.x - extend.x, .y = from.y - extend.y }, .{ .x = to.x + extend.x, .y = to.y + extend.y }, pen);
    }
}

/// A line from `from` to `to` with a head at `to`: two strokes back from the tip at 30° either side,
/// a quarter of the arrow long.
pub fn arrow(renderer: *Renderer2D, from: Vec2f, to: Vec2f, pen: Pen) !void {
    try line(renderer, from, to, pen);
    const back = Vec2f{ .x = (from.x - to.x) / 4, .y = (from.y - to.y) / 4 };
    for ([_]f32{ std.math.pi / 6.0, -std.math.pi / 6.0 }) |angle| {
        const stroke = math.rotate(back, angle);
        try line(renderer, to, .{ .x = to.x + stroke.x, .y = to.y + stroke.y }, pen);
    }
}

/// What `world` draws with.
pub const WorldStyle = struct {
    /// Every collider's outline.
    collider: Pen = .{ .color = .{ .r = 0.3, .g = 1, .b = 0.4, .a = 1 } },
    /// A collider in a touching contact, over its plain outline.
    touching: Pen = .{ .color = .{ .r = 1, .g = 0.3, .b = 0.3, .a = 1 } },
    /// Each touching contact's normal.
    normal: Pen = .{ .color = .{ .r = 1, .g = 0.9, .b = 0.2, .a = 1 } },
    /// World units an arrow for a normal is long.
    normal_length: f32 = 0.8,
    /// How many sides a circle is outlined with.
    circle_sides: u8 = 24,
};

/// The physics world as it stands: every collider outlined, those in a touching contact outlined again
/// in `touching`, and each touching contact's normal as an arrow from `b`'s position — the way `b` is
/// pushed. Speculative contacts are left out: they are near misses the solver held apart, not touches.
/// `contacts` are what the last step returned.
pub fn world(
    comptime User: type,
    renderer: *Renderer2D,
    physics_world: *const physics.World(User),
    contacts: []const physics.World(User).Contact,
    style: WorldStyle,
) !void {
    var buffer: [256]Vec2f = undefined;
    const sides = @max(3, @min(style.circle_sides, buffer.len));
    var bodies = physics_world.iterator();
    while (bodies.next()) |entry| {
        try outline(renderer, entry.value.*, buffer[0..sides], style.collider);
    }
    for (contacts) |contact| {
        if (!contact.touching()) continue;
        // A body removed since the step — a coin collected — has nothing left to outline.
        for ([_]physics.BodyHandle{ contact.a, contact.b }) |handle| {
            if (physics_world.get(handle)) |body| try outline(renderer, body.*, buffer[0..sides], style.touching);
        }
        const b = physics_world.get(contact.b) orelse continue;
        const tip = Vec2f{ .x = b.position.x + contact.normal.x * style.normal_length, .y = b.position.y + contact.normal.y * style.normal_length };
        try arrow(renderer, b.position, tip, style.normal);
    }
}

fn outline(renderer: *Renderer2D, body: anytype, buffer: []Vec2f, pen: Pen) !void {
    const placed = physics.Placed.place(body.collider, body.position, body.rotation);
    try polyline(renderer, placed.outline(buffer), true, pen);
}

test "a line's quad is centred between its ends, as long as the line, at its angle" {
    const pen = Pen{ .color = .white, .width = 0.1, .z = 0.2 };
    const quad = lineQuad(.{ .x = 1, .y = 1 }, .{ .x = 4, .y = 5 }, pen);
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

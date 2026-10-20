//! The screen layer's space (`Renderer2D.drawScreen`): pixels of the output, from its bottom-left
//! corner, y up — the world's orientation, so a sprite or a text is placed the same way in either.
//! What this adds is placing against the output's corners and edges, so a HUD keeps to them as the
//! output resizes.

const std = @import("std");
const math = @import("math");

/// A point of the output a HUD element is placed from.
pub const Anchor = enum {
    bottom_left,
    bottom,
    bottom_right,
    left,
    center,
    right,
    top_left,
    top,
    top_right,
};

/// Where `offset` from `anchor` is, in the screen layer's pixels, for an output of `size`. The offset
/// is y up, as the layer is: a counter 16 pixels in from the top-left is `.{ .x = 16, .y = -16 }` from
/// `.top_left`.
pub fn placeAt(size: math.Size2Du, anchor: Anchor, offset: math.Vec2f) math.Vec2f {
    const width: f32 = @floatFromInt(size.width);
    const height: f32 = @floatFromInt(size.height);
    const x: f32 = switch (anchor) {
        .bottom_left, .left, .top_left => 0,
        .bottom, .center, .top => width / 2,
        .bottom_right, .right, .top_right => width,
    };
    const y: f32 = switch (anchor) {
        .bottom_left, .bottom, .bottom_right => 0,
        .left, .center, .right => height / 2,
        .top_left, .top, .top_right => height,
    };
    return .{ .x = x + offset.x, .y = y + offset.y };
}

test "each anchor is its corner, edge or centre of the output, the offset y up from it" {
    const size: math.Size2Du = .{ .width = 800, .height = 600 };
    try std.testing.expectEqual(math.Vec2f{ .x = 16, .y = 584 }, placeAt(size, .top_left, .{ .x = 16, .y = -16 }));
    try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 0 }, placeAt(size, .bottom_left, .{ .x = 0, .y = 0 }));
    try std.testing.expectEqual(math.Vec2f{ .x = 400, .y = 300 }, placeAt(size, .center, .{ .x = 0, .y = 0 }));
    try std.testing.expectEqual(math.Vec2f{ .x = 790, .y = 10 }, placeAt(size, .bottom_right, .{ .x = -10, .y = 10 }));
    try std.testing.expectEqual(math.Vec2f{ .x = 400, .y = 600 }, placeAt(size, .top, .{ .x = 0, .y = 0 }));
    try std.testing.expectEqual(math.Vec2f{ .x = 800, .y = 300 }, placeAt(size, .right, .{ .x = 0, .y = 0 }));
}

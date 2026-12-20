//! The screen layer's space (`Renderer2D.drawScreen`): pixels of the output, from its bottom-left
//! corner, y up — the world's orientation, so a sprite or a text is placed the same way in either.
//! The camera that draws in it, and placing against the output's corners and edges, so a HUD keeps to
//! them as the output resizes.
//!
//! An entity is put on the screen layer by a `ScreenAnchor`: its transform is then in points from
//! its anchor, scaled by the display's content scale (`place`), so a HUD reads the same size on a
//! dense display and keeps to its corner however the output is sized.

const std = @import("std");
const math = @import("math");
const Orthographic = @import("../../camera/Orthographic.zig");
const SpritePass = @import("../SpritePass.zig");

/// The component that puts an entity, and everything under it, on the screen layer. See
/// `ScreenAnchor.zig`.
pub const ScreenAnchor = @import("ScreenAnchor.zig");

/// The output a frame's screen layer is drawn on: its size in pixels and the display's content scale
/// — 2 on a display with two pixels to a point (`WindowSystem.Canvas.contentScale`).
pub const View = struct {
    size: math.Size2Du,
    content_scale: f32 = 1,
};

/// Where something is drawn: in the world, through the camera, or on the screen layer from an anchor.
pub const Space = union(enum) {
    world,
    screen: Anchor,

    /// Where a placement in this space is drawn on `view`: a world placement as it is; a screen one
    /// through `place`.
    pub fn place(self: Space, placement: math.Transform2D, view: View) math.Transform2D {
        return switch (self) {
            .world => placement,
            .screen => |anchor| screen.place(placement, anchor, view),
        };
    }
};

const screen = @This();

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
pub fn locate(size: math.Size2Du, anchor: Anchor, offset: math.Vec2f) math.Vec2f {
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

/// The screen layer's view of an output of `size`: one unit a pixel, centered on its middle, so its
/// bottom-left corner is the origin and y is up.
pub fn makeCamera(size: math.Size2Du) Orthographic {
    const center = locate(size, .center, .{ .x = 0, .y = 0 });
    var view = Orthographic.init(.{ .projection = .{ .fixed_scale = 1 } });
    view.setTransform(.fromTransform2D(.{ .position = .{ .x = center.x, .y = center.y, .z = 0 }, .scale = .{ .x = 1, .y = 1 }, .rotation = 0 }));
    return view;
}

/// Where a placement in points from `anchor` is in `view`'s pixels: its position scaled by the content
/// scale and offset from the anchor, y up; its scale multiplied by the content scale, so a text's size
/// and a sprite's art are points too; its turn and depth as they are.
pub fn place(placement: math.Transform2D, anchor: Anchor, view: View) math.Transform2D {
    const scale = view.content_scale;
    const at = locate(view.size, anchor, .{ .x = placement.position.x * scale, .y = placement.position.y * scale });
    return .{
        .position = .{ .x = at.x, .y = at.y, .z = placement.position.z },
        .rotation = placement.rotation,
        .scale = .{ .x = placement.scale.x * scale, .y = placement.scale.y * scale },
    };
}

/// What `place` does, as the matrix a quad kept in points is placed by: points from `anchor` to
/// `view`'s pixels, scaled by the content scale.
pub fn computeAffine(anchor: Anchor, view: View) SpritePass.Affine {
    const origin = locate(view.size, anchor, .{ .x = 0, .y = 0 });
    const scale = view.content_scale;
    return .{ .axes = .{ scale, 0, 0, scale }, .origin = .{ origin.x, origin.y, 0 } };
}

/// Where a placement in `view`'s pixels is in points from `anchor`: `place` undone — what a tool
/// dragging something on the screen layer writes back.
pub fn convertToPoints(pixels: math.Transform2D, anchor: Anchor, view: View) math.Transform2D {
    const scale = view.content_scale;
    const origin = locate(view.size, anchor, .{ .x = 0, .y = 0 });
    return .{
        .position = .{ .x = (pixels.position.x - origin.x) / scale, .y = (pixels.position.y - origin.y) / scale, .z = pixels.position.z },
        .rotation = pixels.rotation,
        .scale = .{ .x = pixels.scale.x / scale, .y = pixels.scale.y / scale },
    };
}

/// The map from the world, on the plane at `depth`, to the pixels of an output of `size` seen through
/// `view_projection` — x right and y down from its top-left, unlike the screen layer's space — as an
/// affine, or `null` where the plane
/// is behind the view or seen edge on. Exact for any camera looking straight at the plane, an
/// orthographic one or a perspective one; the plane taken through three of its points otherwise.
pub fn computeWorldToPixels(view_projection: math.Mat4f, size: math.Size2Du, depth: f32) ?SpritePass.Affine {
    const width: f32 = @floatFromInt(size.width);
    const height: f32 = @floatFromInt(size.height);
    var pixels: [3]math.Vec2f = undefined;
    const points = [3]math.Vec2f{ .{ .x = 0, .y = 0 }, .{ .x = 1, .y = 0 }, .{ .x = 0, .y = 1 } };
    for (points, &pixels) |point, *pixel| {
        const m = view_projection;
        const clip = m[0] * @as(@Vector(4, f32), @splat(point.x)) + m[1] * @as(@Vector(4, f32), @splat(point.y)) + m[2] * @as(@Vector(4, f32), @splat(depth)) + m[3];
        if (!(clip[3] > 0)) return null;
        // Clip space's y is -1 at the target's top row.
        pixel.* = .{ .x = (clip[0] / clip[3] + 1) * 0.5 * width, .y = (clip[1] / clip[3] + 1) * 0.5 * height };
    }
    const map: SpritePass.Affine = .{
        .axes = .{ pixels[1].x - pixels[0].x, pixels[1].y - pixels[0].y, pixels[2].x - pixels[0].x, pixels[2].y - pixels[0].y },
        .origin = .{ pixels[0].x, pixels[0].y, 0 },
    };
    if (map.determinant() == 0) return null;
    return map;
}

test "a placement in points is put in pixels from its anchor, scaled by the content scale" {
    const view: View = .{ .size = .{ .width = 800, .height = 600 }, .content_scale = 2 };
    const placement: math.Transform2D = .{ .position = .{ .x = 16, .y = -10, .z = 0.5 }, .rotation = 0.25, .scale = .{ .x = 1, .y = -1 } };
    // 16 points right and 10 down from the top-left corner: 32 pixels in, 20 down from 600.
    const top_left = place(placement, .top_left, view);
    try std.testing.expectEqual(math.Vec3f{ .x = 32, .y = 580, .z = 0.5 }, top_left.position);
    try std.testing.expectEqual(@as(f32, 0.25), top_left.rotation);
    try std.testing.expectEqual(math.Vec2f{ .x = 2, .y = -2 }, top_left.scale);
    // From the bottom-right, the same offset lands 32 pixels right of its corner and 20 below it.
    try std.testing.expectEqual(math.Vec3f{ .x = 832, .y = -20, .z = 0.5 }, place(placement, .bottom_right, view).position);
    try std.testing.expectEqual(math.Vec3f{ .x = 432, .y = 280, .z = 0.5 }, place(placement, .center, view).position);
    // And back, from each anchor.
    for ([_]Anchor{ .top_left, .bottom_right, .center }) |anchor| {
        try std.testing.expectEqual(placement, convertToPoints(place(placement, anchor, view), anchor, view));
    }
    // A world placement is drawn where it is.
    try std.testing.expectEqual(placement, (Space{ .world = {} }).place(placement, view));
}

test "the affine a quad in points is placed by puts it where `place` puts its placement" {
    const view: View = .{ .size = .{ .width = 800, .height = 600 }, .content_scale = 2 };
    const placement: math.Transform2D = .{ .position = .{ .x = 16, .y = -10, .z = 0.5 }, .rotation = 0.25, .scale = .{ .x = 1, .y = -1 } };
    const by_place = SpritePass.Affine.fromTransform(place(placement, .top_right, view));
    const by_affine = computeAffine(.top_right, view).compose(.fromTransform(placement));
    for (by_place.axes, by_affine.axes) |want, got| try std.testing.expectApproxEqAbs(want, got, 1e-5);
    for (by_place.origin, by_affine.origin) |want, got| try std.testing.expectApproxEqAbs(want, got, 1e-4);
}

test "each anchor is its corner, edge or center of the output, the offset y up from it" {
    const size: math.Size2Du = .{ .width = 800, .height = 600 };
    try std.testing.expectEqual(math.Vec2f{ .x = 16, .y = 584 }, locate(size, .top_left, .{ .x = 16, .y = -16 }));
    try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 0 }, locate(size, .bottom_left, .{ .x = 0, .y = 0 }));
    try std.testing.expectEqual(math.Vec2f{ .x = 400, .y = 300 }, locate(size, .center, .{ .x = 0, .y = 0 }));
    try std.testing.expectEqual(math.Vec2f{ .x = 790, .y = 10 }, locate(size, .bottom_right, .{ .x = -10, .y = 10 }));
    try std.testing.expectEqual(math.Vec2f{ .x = 400, .y = 600 }, locate(size, .top, .{ .x = 0, .y = 0 }));
    try std.testing.expectEqual(math.Vec2f{ .x = 800, .y = 300 }, locate(size, .right, .{ .x = 0, .y = 0 }));
}

test {
    _ = @import("ScreenAnchor.zig");
}

test "the world is mapped to the output's pixels, y down, and back by the map's inverse" {
    // A view of 100 x 50 world units about (10, 0), y up, onto an output of 200 x 100 pixels: two pixels
    // a unit, the world's (10, 0) at the output's center, its +y up the output.
    const view_projection: math.Mat4f = .{ .{ 0.02, 0, 0, 0 }, .{ 0, -0.04, 0, 0 }, .{ 0, 0, 1, 0 }, .{ -0.2, 0, 0, 1 } };
    const map = computeWorldToPixels(view_projection, .{ .width = 200, .height = 100 }, 0.5).?;
    const center = map.apply(.{ .x = 10, .y = 0 });
    try std.testing.expectApproxEqAbs(@as(f32, 100), center.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 50), center.y, 1e-4);
    // A unit up in the world is two pixels up the output: y counts down.
    const up = map.apply(.{ .x = 10, .y = 1 });
    try std.testing.expectApproxEqAbs(@as(f32, 48), up.y, 1e-4);
    const back = map.inverse().?.apply(.{ .x = 100, .y = 48 });
    try std.testing.expectApproxEqAbs(@as(f32, 10), back.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 1), back.y, 1e-4);
    // Behind a perspective view's eye, there is no map.
    const behind: math.Mat4f = .{ .{ 1, 0, 0, 0 }, .{ 0, 1, 0, 0 }, .{ 0, 0, 1, 1 }, .{ 0, 0, 0, 0 } };
    try std.testing.expectEqual(@as(?SpritePass.Affine, null), computeWorldToPixels(behind, .{ .width = 10, .height = 10 }, -1));
}

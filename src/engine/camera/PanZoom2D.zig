//! A pan-and-zoom controller for a `Camera` of any kind: held keys pan, the scroll wheel zooms,
//! optionally about a point, and `drag` carries the world along with the cursor. What a debug view,
//! a map or an editor viewport wants. Every field has a default, so `.{}` is a working controller.
//!
//! The keys are `Key`s, which are *positions*, not characters, so WASD keeps its shape under the
//! fingers on any keyboard layout.

const math = @import("math");
const core = @import("core");

const Camera = @import("Camera.zig").Camera;
const Key = core.Input.Key;

const PanZoom2D = @This();

left: Key = .a,
right: Key = .d,
down: Key = .s,
up: Key = .w,
/// World units per second, at the camera's current zoom. Not scaled by zoom: at high zoom this
/// crosses the screen more slowly, which is what keeps fine positioning possible.
pan_speed: f32 = 2.0,
/// The zoom factor per scroll notch, minus one — 0.25 makes one notch up zoom in by 25%. Applied as
/// a power of the notch count, so a frame that accumulates many notches compounds rather than
/// multiplying by a factor that can reach zero.
zoom_speed: f32 = 0.25,
/// Bounds on the projection's scalar, in its own units (see `Camera.clampZoom`). `null`
/// leaves the zoom unbounded, which a fitted projection reaching zero or negative would make wrong
/// — set this for anything a player can scroll.
zoom_range: ?[2]f32 = null,

/// What a frame of input asks the camera to do. `update` reads one from `Input`; `apply` takes one
/// a caller built itself.
pub const Intent = struct {
    /// -1, 0 or 1 on each axis; +y is up.
    pan: math.Vec2f = .{ .x = 0, .y = 0 },
    /// Scroll notches this frame; positive zooms in.
    scroll: f32 = 0,
    /// Zoom about this point rather than the view's centre, so what is under the cursor stays under
    /// it — how every editor and map zooms. `null` zooms about the centre.
    pivot: ?Pivot = null,
};

/// A point on the render target, in pixels from its top-left, and the target's size.
pub const Pivot = struct {
    pixel: math.Vec2f,
    target_size: math.Size2Du,
};

/// Read this frame's input and move `camera` accordingly.
pub fn update(self: PanZoom2D, camera: *Camera, input: core.Input, dt: f32) void {
    var intent: Intent = .{ .scroll = input.scrollDelta().y };
    if (input.isKeyDown(self.left)) intent.pan.x -= 1;
    if (input.isKeyDown(self.right)) intent.pan.x += 1;
    if (input.isKeyDown(self.down)) intent.pan.y -= 1;
    if (input.isKeyDown(self.up)) intent.pan.y += 1;
    self.apply(camera, intent, dt);
}

/// Move `camera` by an already-read intent: pan, zoom, clamp to `zoom_range`, then keep the
/// pivot's world point under its pixel at the zoom that resulted.
///
/// Amends the camera's own transform, so whatever else moved the camera this frame is kept.
pub fn apply(self: PanZoom2D, camera: *Camera, intent: Intent, dt: f32) void {
    if (intent.pan.x != 0 or intent.pan.y != 0) {
        var panned = camera.transform();
        panned.position.x += intent.pan.x * self.pan_speed * dt;
        panned.position.y += intent.pan.y * self.pan_speed * dt;
        camera.setTransform(panned);
    }
    const pivoted = if (intent.pivot) |pivot| camera.pixelToWorld(pivot.pixel, pivot.target_size) else null;
    if (intent.scroll != 0) {
        // `pow`, not `1 + scroll * speed`: scroll is summed over the frame, and the linear factor
        // is 0 at four notches out and negative past it — a scale `visibleExtent` divides by. A power
        // stays positive for any scroll, and one notch out exactly undoes one notch in.
        camera.zoomBy(std.math.pow(f32, 1.0 + self.zoom_speed, intent.scroll));
    }
    // Clamped every frame rather than only after a zoom, so a range set while the camera is already
    // outside it takes hold immediately.
    if (self.zoom_range) |range| camera.clampZoom(range[0], range[1]);
    // After the clamp, so the correction is for the zoom that actually happened: move the camera by
    // however far the world point under the pivot drifted from under its pixel.
    if (intent.pivot) |pivot| {
        const drifted = camera.pixelToWorld(pivot.pixel, pivot.target_size);
        var moved = camera.transform();
        moved.position.x += pivoted.?.x - drifted.x;
        moved.position.y += pivoted.?.y - drifted.y;
        camera.setTransform(moved);
    }
}

/// Move `camera` so the world point that was under pixel `from` is under pixel `to` — dragging the view
/// with the mouse, the world following the cursor. Pixels on a target of `target_size`.
pub fn drag(camera: *Camera, from: math.Vec2f, to: math.Vec2f, target_size: math.Size2Du) void {
    const grabbed = camera.pixelToWorld(from, target_size);
    const now = camera.pixelToWorld(to, target_size);
    var moved = camera.transform();
    moved.position.x += grabbed.x - now.x;
    moved.position.y += grabbed.y - now.y;
    camera.setTransform(moved);
}

const std = @import("std");

test "panning moves the camera by speed times time, in the pressed direction" {
    var camera: Camera = .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 100 } }) };
    const controller: PanZoom2D = .{ .pan_speed = 4 };
    controller.apply(&camera, .{ .pan = .{ .x = 1, .y = -1 } }, 0.5);
    try std.testing.expectApproxEqAbs(@as(f32, 2), camera.transform().position.x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, -2), camera.transform().position.y, 1e-6);
}

test "panning amends the camera's transform rather than replacing it" {
    var camera: Camera = .{ .orthographic = .init(.{
        .projection = .{ .fixed_scale = 100 },
        .transform = .fromTransform2D(.{ .position = .{ .x = 3, .y = 0, .z = 0 }, .rotation = 0.5, .scale = .{ .x = 2, .y = 2 } }),
    }) };
    const controller: PanZoom2D = .{ .pan_speed = 1 };
    controller.apply(&camera, .{ .pan = .{ .x = 1, .y = 0 } }, 1);
    try std.testing.expectApproxEqAbs(@as(f32, 4), camera.transform().position.x, 1e-6);
    try std.testing.expectEqual(math.Quat.fromAxisAngle(.{ .x = 0, .y = 0, .z = 1 }, 0.5), camera.transform().rotation);
    try std.testing.expectEqual(@as(f32, 2), camera.transform().scale.x);
}

test "scrolling up zooms in and the range holds it" {
    var camera: Camera = .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 100 } }) };
    const controller: PanZoom2D = .{ .zoom_speed = 0.5, .zoom_range = .{ 50, 120 } };

    controller.apply(&camera, .{ .scroll = 1 }, 0);
    // 100 * 1.5 = 150, held at the top of the range.
    try std.testing.expectEqual(@as(f32, 120), camera.zoomScalar());

    controller.apply(&camera, .{ .scroll = -1 }, 0);
    // 120 / 1.5 = 80: zooming out on a fixed-scale camera lowers pixels per unit.
    try std.testing.expectApproxEqAbs(@as(f32, 80), camera.zoomScalar(), 1e-4);
}

test "a burst of scroll never drives the zoom to zero or below" {
    // Eight notches out in one frame, with no range to catch it. The linear factor 1 - 8 * 0.25
    // would be -1; the power is 1.25^-8.
    var camera: Camera = .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 100 } }) };
    (PanZoom2D{}).apply(&camera, .{ .scroll = -8 }, 0);
    try std.testing.expect(camera.zoomScalar() > 0);
    try std.testing.expectApproxEqAbs(100 * std.math.pow(f32, 1.25, -8), camera.zoomScalar(), 1e-3);
}

test "zooming about a pivot keeps the world point under it in place" {
    var camera: Camera = .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 100 } }) };
    const size = math.Size2Du{ .width = 800, .height = 600 };
    const pivot = PanZoom2D.Pivot{ .pixel = .{ .x = 700, .y = 100 }, .target_size = size };
    const before = camera.pixelToWorld(pivot.pixel, size);

    // Held at the range's top, so the correction has to follow the clamped zoom, not the asked-for one.
    (PanZoom2D{ .zoom_range = .{ 50, 140 } }).apply(&camera, .{ .scroll = 3, .pivot = pivot }, 0);
    try std.testing.expectEqual(@as(f32, 140), camera.zoomScalar());
    const after = camera.pixelToWorld(pivot.pixel, size);
    try std.testing.expectApproxEqAbs(before.x, after.x, 1e-4);
    try std.testing.expectApproxEqAbs(before.y, after.y, 1e-4);
}

test "dragging carries the world point under the cursor along with it" {
    var camera: Camera = .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 50 }, .transform = .fromTransform2D(.{ .position = .{ .x = 2, .y = 1, .z = 0 }, .rotation = 0.3, .scale = .{ .x = 1, .y = 1 } }) }) };
    const size = math.Size2Du{ .width = 640, .height = 480 };
    const from = math.Vec2f{ .x = 100, .y = 400 };
    const to = math.Vec2f{ .x = 350, .y = 120 };
    const grabbed = camera.pixelToWorld(from, size);
    PanZoom2D.drag(&camera, from, to, size);
    const under = camera.pixelToWorld(to, size);
    try std.testing.expectApproxEqAbs(grabbed.x, under.x, 1e-4);
    try std.testing.expectApproxEqAbs(grabbed.y, under.y, 1e-4);
}

test "no intent leaves the camera untouched" {
    var camera: Camera = .{ .orthographic = .init(.{ .projection = .{ .fit_height = 2 } }) };
    const before = camera.transform();
    (PanZoom2D{}).apply(&camera, .{}, 1);
    try std.testing.expectEqual(before, camera.transform());
    try std.testing.expectEqual(@as(f32, 2), camera.zoomScalar());
}

const math = @import("math");
const core = @import("core");

const Orthographic = @import("Orthographic.zig");
const Key = core.WindowSystem.Key;

const PanZoom = @This();

/// A pan-and-zoom controller for an `Orthographic` camera: held keys pan, the scroll wheel zooms.
///
/// **Opt-in, and separate from the camera.** A camera is a view; how it moves is a gameplay decision
/// — a platformer follows the player, a strategy game pans at the screen edge. This is the
/// controller a debug view, a sandbox or an editor viewport wants, so it is offered rather than
/// built in. Every field has a default, so `.{}` is a working controller.
///
/// The keys are `Key`s, which are *positions* (see `src/core/CLAUDE.md`), so WASD keeps its shape
/// under the fingers on any keyboard layout.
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
/// Bounds on the projection's scalar, in its own units (see `Orthographic.clampZoom`). `null`
/// leaves the zoom unbounded, which a fitted projection reaching zero or negative would make wrong
/// — set this for anything a player can scroll.
zoom_range: ?[2]f32 = null,

/// What a frame of input asks the camera to do. Separated from reading `Input` so the camera maths
/// is testable without a window system.
pub const Intent = struct {
    /// -1, 0 or 1 on each axis; +y is up.
    pan: math.Vec2f = .{ .x = 0, .y = 0 },
    /// Scroll notches this frame; positive zooms in.
    scroll: f32 = 0,
};

/// Read this frame's input and move `camera` accordingly.
pub fn update(self: PanZoom, camera: *Orthographic, input: core.Input, dt: f32) void {
    var intent: Intent = .{ .scroll = input.scrollDelta().y };
    if (input.isKeyDown(self.left)) intent.pan.x -= 1;
    if (input.isKeyDown(self.right)) intent.pan.x += 1;
    if (input.isKeyDown(self.down)) intent.pan.y -= 1;
    if (input.isKeyDown(self.up)) intent.pan.y += 1;
    self.apply(camera, intent, dt);
}

/// Move `camera` by an already-read intent.
///
/// Amends the camera's own transform rather than holding a copy — `Orthographic.transform` exists so
/// that a pan is a change *to* the current transform, and a controller with a second copy would
/// overwrite anything else that moved the camera.
pub fn apply(self: PanZoom, camera: *Orthographic, intent: Intent, dt: f32) void {
    if (intent.pan.x != 0 or intent.pan.y != 0) {
        var panned = camera.transform();
        panned.translation.x += intent.pan.x * self.pan_speed * dt;
        panned.translation.y += intent.pan.y * self.pan_speed * dt;
        camera.setTransform(panned);
    }
    if (intent.scroll != 0) {
        // `pow`, not `1 + scroll * speed`: scroll is summed over the frame, and the linear form gave a
        // factor of 0 at four notches out and negative past it — a zero or negative scale that
        // `visibleExtent` then divides by. A power stays positive for any scroll, and one notch out
        // exactly undoes one notch in.
        camera.zoomBy(std.math.pow(f32, 1.0 + self.zoom_speed, intent.scroll));
    }
    // Clamped every frame rather than only after a zoom, so a range set while the camera is already
    // outside it takes hold immediately.
    if (self.zoom_range) |range| camera.clampZoom(range[0], range[1]);
}

const std = @import("std");

test "panning moves the camera by speed times time, in the pressed direction" {
    var camera = Orthographic.init(.{ .projection = .{ .fixed_scale = 100 } });
    const controller: PanZoom = .{ .pan_speed = 4 };
    controller.apply(&camera, .{ .pan = .{ .x = 1, .y = -1 } }, 0.5);
    try std.testing.expectApproxEqAbs(@as(f32, 2), camera.transform().translation.x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, -2), camera.transform().translation.y, 1e-6);
}

test "panning amends the camera's transform rather than replacing it" {
    var camera = Orthographic.init(.{
        .projection = .{ .fixed_scale = 100 },
        .transform = .{ .translation = .{ .x = 3, .y = 0, .z = 0 }, .rotation = 0.5, .scale = .{ .x = 2, .y = 2 } },
    });
    const controller: PanZoom = .{ .pan_speed = 1 };
    controller.apply(&camera, .{ .pan = .{ .x = 1, .y = 0 } }, 1);
    try std.testing.expectApproxEqAbs(@as(f32, 4), camera.transform().translation.x, 1e-6);
    try std.testing.expectEqual(@as(f32, 0.5), camera.transform().rotation);
    try std.testing.expectEqual(@as(f32, 2), camera.transform().scale.x);
}

test "scrolling up zooms in and the range holds it" {
    var camera = Orthographic.init(.{ .projection = .{ .fixed_scale = 100 } });
    const controller: PanZoom = .{ .zoom_speed = 0.5, .zoom_range = .{ 50, 120 } };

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
    var camera = Orthographic.init(.{ .projection = .{ .fixed_scale = 100 } });
    (PanZoom{}).apply(&camera, .{ .scroll = -8 }, 0);
    try std.testing.expect(camera.zoomScalar() > 0);
    try std.testing.expectApproxEqAbs(100 * std.math.pow(f32, 1.25, -8), camera.zoomScalar(), 1e-3);
}

test "no intent leaves the camera untouched" {
    var camera = Orthographic.init(.{ .projection = .{ .fit_height = 2 } });
    const before = camera.transform();
    (PanZoom{}).apply(&camera, .{}, 1);
    try std.testing.expectEqual(before, camera.transform());
    try std.testing.expectEqual(@as(f32, 2), camera.zoomScalar());
}

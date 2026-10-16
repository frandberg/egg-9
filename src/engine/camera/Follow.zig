const std = @import("std");
const math = @import("math");

const Orthographic = @import("Orthographic.zig");

const Follow = @This();

/// A camera controller that follows a point — a platformer's player — with a dead zone, smoothing and
/// optional level bounds.
///
/// **A controller beside the camera, like `PanZoom`, not a camera mode.** How a camera moves is the
/// applet's decision; this is the one nearly every side-on view writes, and the parts that are easy to
/// get wrong are the same every time: smoothing that depends on the frame rate, and bounds that let
/// the view show past the level's edge.
///
/// **Smoothing is `1 - exp(-rate·dt)` per update, never `rate·dt`.** The exponential form closes the
/// same fraction of the gap per second at any frame rate; the linear form follows faster at a lower
/// frame rate and overshoots once `rate·dt` passes 1. `"smoothing is the same at 60 and 120 Hz"` pins
/// it.
///
/// Every field has a default, so `.{}` is a working controller.
///
/// `dead_zone`: half the size of the box around the camera's centre the target may move in without the camera
/// moving, in world units. Zero follows exactly.
dead_zone: math.Vec2f = .{ .x = 1, .y = 0.75 },
/// How fast the camera closes on where the dead zone wants it: the fraction of the gap left after one
/// second is `exp(-rate)`. `null` snaps.
rate: ?f32 = 6,
/// The world rectangle the view must stay inside — the level's extent. A view larger than the bounds
/// on an axis is centred on them on that axis. `null` is unbounded.
bounds: ?math.AABB2f = null,

/// Move `camera` toward keeping `target` inside the dead zone, then clamp to `bounds`. `target_size`
/// is the render target's size in pixels, which with the camera's projection gives the visible extent.
///
/// The bounds clamp uses the camera's projection only, not its transform's scale or rotation — the
/// view of an unrotated, unscaled camera, which is what a follow camera is.
pub fn update(self: Follow, camera: *Orthographic, target: math.Vec2f, target_size: math.Size2Du, dt: f32) void {
    var transform = camera.transform();
    const centre = math.Vec2f{ .x = transform.translation.x, .y = transform.translation.y };

    // Where the camera must be for the target to sit on the dead zone's edge, per axis; unchanged
    // while the target is inside it.
    const desired = math.Vec2f{
        .x = toward(centre.x, target.x, self.dead_zone.x),
        .y = toward(centre.y, target.y, self.dead_zone.y),
    };
    const blend: f32 = if (self.rate) |rate| 1 - @exp(-rate * dt) else 1;
    var next = math.Vec2f{
        .x = centre.x + (desired.x - centre.x) * blend,
        .y = centre.y + (desired.y - centre.y) * blend,
    };

    if (self.bounds) |bounds| {
        const extent = camera.visibleExtent(target_size);
        next.x = clampAxis(next.x, extent.width * 0.5, bounds.min.x, bounds.max.x);
        next.y = clampAxis(next.y, extent.height * 0.5, bounds.min.y, bounds.max.y);
    }

    transform.translation.x = next.x;
    transform.translation.y = next.y;
    camera.setTransform(transform);
}

/// The camera coordinate that puts `target` on the edge of a dead zone of half-width `half`, or
/// `centre` if it is already inside.
fn toward(centre: f32, target: f32, half: f32) f32 {
    if (target > centre + half) return target - half;
    if (target < centre - half) return target + half;
    return centre;
}

/// `centre` kept so a view of half-width `half` stays inside `[min, max]`, or the middle of the range
/// when the view is wider than it.
fn clampAxis(centre: f32, half: f32, min: f32, max: f32) f32 {
    if (max - min <= 2 * half) return (min + max) * 0.5;
    return std.math.clamp(centre, min + half, max - half);
}

fn testCamera() Orthographic {
    // 10 px per unit on a 200 x 100 target: a 20 x 10 view.
    return Orthographic.init(.{ .projection = .{ .fixed_scale = 10 } });
}

const test_size = math.Size2Du{ .width = 200, .height = 100 };

fn position(camera: Orthographic) math.Vec2f {
    return .{ .x = camera.transform().translation.x, .y = camera.transform().translation.y };
}

test "a target inside the dead zone does not move the camera" {
    var camera = testCamera();
    const follow = Follow{ .dead_zone = .{ .x = 2, .y = 1 } };
    follow.update(&camera, .{ .x = 1.9, .y = -0.9 }, test_size, 1.0 / 60.0);
    try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 0 }, position(camera));
}

test "with no smoothing, the camera puts the target on the dead zone's edge" {
    var camera = testCamera();
    const follow = Follow{ .dead_zone = .{ .x = 2, .y = 1 }, .rate = null };
    follow.update(&camera, .{ .x = 5, .y = -4 }, test_size, 1.0 / 60.0);
    // 5 is 3 past the right edge at 2; -4 is 3 past the bottom edge at -1.
    try std.testing.expectEqual(math.Vec2f{ .x = 3, .y = -3 }, position(camera));
}

test "smoothing is the same at 60 and 120 Hz" {
    var slow = testCamera();
    var fast = testCamera();
    const follow = Follow{ .dead_zone = .{ .x = 0, .y = 0 }, .rate = 4 };
    const target = math.Vec2f{ .x = 10, .y = 0 };
    for (0..30) |_| follow.update(&slow, target, test_size, 1.0 / 60.0);
    for (0..60) |_| follow.update(&fast, target, test_size, 1.0 / 120.0);
    // Half a second at rate 4: the gap left is 10·exp(-2) = 1.353, so the camera is at 8.647 either way.
    try std.testing.expectApproxEqAbs(@as(f32, 10 - 10 * @exp(@as(f32, -2))), position(slow).x, 1e-3);
    try std.testing.expectApproxEqAbs(position(slow).x, position(fast).x, 1e-3);
}

test "bounds keep the view inside the level, and centre a view wider than it" {
    var camera = testCamera();
    // The view is 20 x 10. The level is 30 wide (room to move 5 either way) and 6 tall (smaller than
    // the view, so the camera centres on it vertically).
    const follow = Follow{ .dead_zone = .{ .x = 0, .y = 0 }, .rate = null, .bounds = .{
        .min = .{ .x = -15, .y = 0 },
        .max = .{ .x = 15, .y = 6 },
    } };
    follow.update(&camera, .{ .x = 100, .y = -50 }, test_size, 1.0 / 60.0);
    try std.testing.expectEqual(math.Vec2f{ .x = 5, .y = 3 }, position(camera));
}

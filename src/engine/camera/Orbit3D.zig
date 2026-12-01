//! An orbit controller for a `Camera` over a 3D world: a drag turns the camera round a point it looks
//! at — the pivot — another slides the pivot and the camera across the view together, and the scroll
//! wheel brings the camera nearer the pivot or farther from it. What a model viewer, a strategy game's
//! camera or an editor's 3D view wants. Every field has a default, so `.{}` is a working controller;
//! the pivot is the app's to set — on what it frames, on what was picked.
//!
//! **It keeps the camera level**, as `Fly3D` does: each turn is read back from where the camera looks
//! and the camera set from its yaw and pitch alone, pitch held short of straight up or down. **And it
//! keeps the pivot ahead of the camera**: each frame the pivot is moved onto the camera's view at the
//! depth it had, so a camera turned by something else since — a fly, an app — orbits what is in front
//! of it rather than jumping back to face the old pivot.

const std = @import("std");
const math = @import("math");
const core = @import("core");

const Camera = @import("Camera.zig").Camera;

const Orbit3D = @This();

/// What the camera turns round and looks at, in the world.
pivot: math.Vec3f = .{ .x = 0, .y = 0, .z = 0 },
/// The button that turns the camera round the pivot while held.
orbit_button: core.Input.MouseButton = .left,
/// The button that slides the pivot and the camera across the view while held.
pan_button: core.Input.MouseButton = .middle,
/// Radians per pixel the cursor moves while orbiting.
orbit_speed: f32 = 0.005,
/// How far a pixel the cursor moves slides the view, as a share of the distance to the pivot — so a
/// drag moves what is at the pivot's depth about as fast as the cursor at any distance.
pan_speed: f32 = 0.0015,
/// How much nearer one notch of the wheel brings the camera: the distance shrinks by this share.
dolly_speed: f32 = 0.15,
/// The nearest the camera comes to the pivot, in world units.
min_distance: f32 = 0.05,
/// How far up or down the camera may look, in radians.
max_pitch: f32 = std.math.degreesToRadians(89.0),

/// What a frame of input asks the camera to do. `update` reads one from `Input`; `apply` takes one a
/// caller built itself.
pub const Intent = struct {
    /// Radians the view turns round the pivot: x to the right, y up — the camera's eye moves the other
    /// way, so the pivot stays ahead.
    orbit: math.Vec2f = .{ .x = 0, .y = 0 },
    /// How far the pivot and the camera slide across the view, in distances to the pivot: x to the
    /// right, y up.
    pan: math.Vec2f = .{ .x = 0, .y = 0 },
    /// Wheel notches toward the pivot; negative is away from it.
    dolly: f32 = 0,
};

/// Read this frame's input and move `camera` accordingly.
pub fn update(self: *Orbit3D, camera: *Camera, input: core.Input) void {
    var intent: Intent = .{};
    const delta = input.cursorDelta();
    // A target's pixels count down; the cursor moving up is up.
    if (input.isMouseButtonDown(self.orbit_button)) intent.orbit = .{ .x = delta.x * self.orbit_speed, .y = -delta.y * self.orbit_speed };
    // The view follows the cursor: dragging right slides the pivot left.
    if (input.isMouseButtonDown(self.pan_button)) intent.pan = .{ .x = -delta.x * self.pan_speed, .y = delta.y * self.pan_speed };
    intent.dolly = input.scrollDelta().y;
    self.apply(camera, intent);
}

/// Turn `camera` round the pivot by an already-read intent, slide them both, and dolly the camera along
/// its view — the pivot moved first onto the camera's view at the depth it had.
pub fn apply(self: *Orbit3D, camera: *Camera, intent: Intent) void {
    var placed = camera.transform();
    const looking = placed.forward();
    var distance = @max(math.Vector.dot(math.Vector.sub(self.pivot, placed.position), looking), self.min_distance);
    self.pivot = math.Vector.add(placed.position, math.Vector.mulScalar(looking, distance));

    const yaw = std.math.atan2(looking.x, looking.z) + intent.orbit.x;
    const pitch = std.math.clamp(std.math.asin(std.math.clamp(looking.y, -1, 1)) + intent.orbit.y, -self.max_pitch, self.max_pitch);
    // Looking up is a negative turn about +x.
    placed.rotation = math.Quat.fromEuler(.{ .x = -pitch, .y = yaw, .z = 0 });

    // Along the turned view's axes, so a slide right is along what the view now shows as right.
    const across = math.Vector.add(
        math.Vector.mulScalar(placed.rotation.rotate(.{ .x = 1, .y = 0, .z = 0 }), intent.pan.x * distance),
        math.Vector.mulScalar(placed.rotation.rotate(.{ .x = 0, .y = 1, .z = 0 }), intent.pan.y * distance),
    );
    self.pivot = math.Vector.add(self.pivot, across);
    // A power of the notch count: a frame's notches are summed, and a linear step would cross the
    // pivot after a few.
    distance = @max(distance * std.math.pow(f32, 1 - self.dolly_speed, intent.dolly), self.min_distance);
    placed.position = math.Vector.sub(self.pivot, math.Vector.mulScalar(placed.rotation.rotate(.{ .x = 0, .y = 0, .z = 1 }), distance));
    camera.setTransform(placed);
}

const tolerance = 1e-4;

fn expectNear(expected: math.Vec3f, actual: math.Vec3f) !void {
    try std.testing.expectApproxEqAbs(expected.x, actual.x, tolerance);
    try std.testing.expectApproxEqAbs(expected.y, actual.y, tolerance);
    try std.testing.expectApproxEqAbs(expected.z, actual.z, tolerance);
}

/// A camera 5 back from `pivot` along -z, looking at it.
fn cameraBefore(pivot: math.Vec3f) Camera {
    return .{ .perspective = .init(.{ .projection = .{ .fov_y = 1 }, .transform = .{ .position = math.Vector.sub(pivot, .{ .x = 0, .y = 0, .z = 5 }) } }) };
}

test "orbiting keeps the camera's distance from the pivot, looking at it" {
    const pivot: math.Vec3f = .{ .x = 1, .y = 2, .z = 3 };
    var camera = cameraBefore(pivot);
    var controller: Orbit3D = .{ .pivot = pivot };
    controller.apply(&camera, .{ .orbit = .{ .x = 0.7, .y = 0.3 } });
    const placed = camera.transform();
    const to_pivot = math.Vector.sub(pivot, placed.position);
    try std.testing.expectApproxEqAbs(@as(f32, 5), math.Vector.length(to_pivot), tolerance);
    try expectNear(math.Vector.normalize(to_pivot), placed.forward());
    // The view turned right and up by what was asked: the eye went left and down.
    try std.testing.expectApproxEqAbs(@as(f32, 0.7), std.math.atan2(placed.forward().x, placed.forward().z), tolerance);
    try std.testing.expectApproxEqAbs(@as(f32, 0.3), std.math.asin(placed.forward().y), tolerance);
    try expectNear(pivot, controller.pivot);
}

test "a pan slides the pivot and the camera alike, along the view's own axes" {
    const pivot: math.Vec3f = .{ .x = 0, .y = 0, .z = 0 };
    var camera = cameraBefore(pivot);
    var controller: Orbit3D = .{ .pivot = pivot };
    // A quarter turn right first: the view's right is now -z.
    controller.apply(&camera, .{ .orbit = .{ .x = std.math.pi / 2.0, .y = 0 } });
    const before = camera.transform().position;
    controller.apply(&camera, .{ .pan = .{ .x = 0.2, .y = 0.1 } });
    // In distances to the pivot, 5: one along the right, half a unit up.
    const moved: math.Vec3f = .{ .x = 0, .y = 0.5, .z = -1 };
    try expectNear(moved, controller.pivot);
    try expectNear(math.Vector.add(before, moved), camera.transform().position);
}

test "a dolly never takes the camera past the pivot" {
    const pivot: math.Vec3f = .{ .x = 0, .y = 1, .z = 0 };
    var camera = cameraBefore(pivot);
    var controller: Orbit3D = .{ .pivot = pivot };
    controller.apply(&camera, .{ .dolly = 1 });
    try std.testing.expectApproxEqAbs(@as(f32, 5 * 0.85), math.Vector.length(math.Vector.sub(pivot, camera.transform().position)), tolerance);
    controller.apply(&camera, .{ .dolly = 500 });
    const placed = camera.transform();
    try std.testing.expectApproxEqAbs(controller.min_distance, math.Vector.dot(math.Vector.sub(pivot, placed.position), placed.forward()), tolerance);
    // Still facing the way it did.
    try expectNear(.{ .x = 0, .y = 0, .z = 1 }, placed.forward());
}

test "the pitch stops short of straight up and down, and no roll builds up" {
    var camera = cameraBefore(.{ .x = 0, .y = 0, .z = 0 });
    var controller: Orbit3D = .{};
    for (0..10) |_| controller.apply(&camera, .{ .orbit = .{ .x = 0, .y = 1 } });
    try std.testing.expectApproxEqAbs(@sin(controller.max_pitch), camera.transform().forward().y, tolerance);
    var turn: f32 = 0.41;
    for (0..500) |_| {
        controller.apply(&camera, .{ .orbit = .{ .x = turn, .y = -turn * 0.3 } });
        turn = -turn * 0.97;
    }
    try std.testing.expectApproxEqAbs(@as(f32, 0), camera.transform().right().y, tolerance);
}

test "a camera turned away from its pivot orbits what is ahead of it, without a jump" {
    var camera = cameraBefore(.{ .x = 0, .y = 0, .z = 0 });
    var controller: Orbit3D = .{ .pivot = .{ .x = 0, .y = 0, .z = 0 } };
    // Something else turns the camera to look along +x.
    var turned = camera.transform();
    turned.rotation = .fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, std.math.pi / 2.0);
    camera.setTransform(turned);
    controller.apply(&camera, .{});
    // Nothing moved, and the pivot is ahead at the depth the old one had along the new view: none, so
    // the nearest the camera comes.
    try expectNear(turned.position, camera.transform().position);
    try expectNear(math.Vector.add(turned.position, .{ .x = controller.min_distance, .y = 0, .z = 0 }), controller.pivot);
}

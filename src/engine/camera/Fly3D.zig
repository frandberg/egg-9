//! A fly controller for a `Camera` over a 3D world: held keys move it in its own frame — forward and
//! back, left and right, down and up — and the cursor turns it while a mouse button is held: yaw about
//! the world's +y, pitch about its own right, held short of straight up or down. What a level's
//! walkthrough, a debug camera or an editor's 3D view wants. Every field has a default, so `.{}` is a
//! working controller.
//!
//! **It keeps the camera level.** Each turn is read back from where the camera looks — its yaw and its
//! pitch — and the camera set from those alone, so a roll never builds up from rounding, and one
//! something else gave the camera is undone. What else moved the camera this frame is kept otherwise.

const std = @import("std");
const math = @import("math");
const core = @import("core");

const Camera = @import("Camera.zig").Camera;
const Key = core.Input.Key;

const Fly3D = @This();

forward: Key = .w,
back: Key = .s,
left: Key = .a,
right: Key = .d,
down: Key = .q,
up: Key = .e,
/// The button the cursor turns the camera while held; `null` turns it whenever the cursor moves, for a
/// cursor the app has captured.
look_button: ?core.Input.MouseButton = .right,
/// World units per second.
move_speed: f32 = 5,
/// Radians per pixel the cursor moves.
look_speed: f32 = 0.003,
/// How far up or down the camera may look, in radians: short of a quarter turn, where yaw would lose
/// its meaning.
max_pitch: f32 = std.math.degreesToRadians(89.0),

/// What a frame of input asks the camera to do. `update` reads one from `Input`; `apply` takes one a
/// caller built itself.
pub const Intent = struct {
    /// -1, 0 or 1 on each axis, in the camera's own frame: +x right, +y up, +z forward.
    move: math.Vec3f = .{ .x = 0, .y = 0, .z = 0 },
    /// Radians to turn this frame: x to the right, y up.
    look: math.Vec2f = .{ .x = 0, .y = 0 },
};

/// Read this frame's input and move `camera` accordingly.
pub fn update(self: Fly3D, camera: *Camera, input: core.Input, dt: f32) void {
    var intent: Intent = .{};
    if (input.isKeyDown(self.right)) intent.move.x += 1;
    if (input.isKeyDown(self.left)) intent.move.x -= 1;
    if (input.isKeyDown(self.up)) intent.move.y += 1;
    if (input.isKeyDown(self.down)) intent.move.y -= 1;
    if (input.isKeyDown(self.forward)) intent.move.z += 1;
    if (input.isKeyDown(self.back)) intent.move.z -= 1;
    const looking = if (self.look_button) |button| input.isMouseButtonDown(button) else true;
    if (looking) {
        const delta = input.cursorDelta();
        // A target's pixels count down; looking up is the cursor moving up.
        intent.look = .{ .x = delta.x * self.look_speed, .y = -delta.y * self.look_speed };
    }
    self.apply(camera, intent, dt);
}

/// Turn `camera` by an already-read intent's look, then move it by its move in the frame that results,
/// `move_speed` world units a second — a diagonal no faster than a straight move.
pub fn apply(self: Fly3D, camera: *Camera, intent: Intent, dt: f32) void {
    var placed = camera.transform();
    const looking = placed.forward();
    const yaw = std.math.atan2(looking.x, looking.z) + intent.look.x;
    const pitch = std.math.clamp(std.math.asin(std.math.clamp(looking.y, -1, 1)) + intent.look.y, -self.max_pitch, self.max_pitch);
    // Yaw turns about the world's up, +z toward +x; pitch about the camera's right, +z toward +y,
    // which is a negative turn about +x.
    placed.rotation = math.Quat.fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, yaw).mul(.fromAxisAngle(.{ .x = 1, .y = 0, .z = 0 }, -pitch));
    var move = intent.move;
    if (math.Vector.length(move) > 1) move = math.Vector.normalize(move);
    placed.position = math.Vector.add(placed.position, math.Vector.mulScalar(placed.rotation.rotate(move), self.move_speed * dt));
    camera.setTransform(placed);
}

const tolerance = 1e-4;

fn testCamera() Camera {
    return .{ .perspective = .init(.{ .projection = .{ .fov_y = 1 } }) };
}

test "forward moves along where the camera looks, after its turn" {
    var camera = testCamera();
    const controller: Fly3D = .{ .move_speed = 2 };
    // A quarter turn right: forward is +x.
    controller.apply(&camera, .{ .look = .{ .x = std.math.pi / 2.0, .y = 0 }, .move = .{ .x = 0, .y = 0, .z = 1 } }, 0.5);
    const placed = camera.transform();
    try std.testing.expectApproxEqAbs(@as(f32, 1), placed.position.x, tolerance);
    try std.testing.expectApproxEqAbs(@as(f32, 0), placed.position.z, tolerance);
    // Looking up, forward rises.
    controller.apply(&camera, .{ .look = .{ .x = 0, .y = std.math.pi / 6.0 }, .move = .{ .x = 0, .y = 0, .z = 1 } }, 1);
    try std.testing.expectApproxEqAbs(@as(f32, 2 * @sin(std.math.pi / 6.0)), camera.transform().position.y, tolerance);
}

test "two half steps move as far as one step" {
    const controller: Fly3D = .{};
    var whole = testCamera();
    var halves = testCamera();
    const intent: Intent = .{ .move = .{ .x = 1, .y = 0, .z = 1 } };
    controller.apply(&whole, intent, 0.2);
    controller.apply(&halves, intent, 0.1);
    controller.apply(&halves, intent, 0.1);
    try std.testing.expectApproxEqAbs(whole.transform().position.x, halves.transform().position.x, tolerance);
    try std.testing.expectApproxEqAbs(whole.transform().position.z, halves.transform().position.z, tolerance);
    // A diagonal is no faster than a straight move.
    try std.testing.expectApproxEqAbs(controller.move_speed * 0.2, math.Vector.length(whole.transform().position), tolerance);
}

test "pitch stops short of straight up and down" {
    var camera = testCamera();
    const controller: Fly3D = .{};
    for (0..10) |_| controller.apply(&camera, .{ .look = .{ .x = 0, .y = 1 } }, 0);
    try std.testing.expectApproxEqAbs(@sin(controller.max_pitch), camera.transform().forward().y, tolerance);
    for (0..20) |_| controller.apply(&camera, .{ .look = .{ .x = 0, .y = -1 } }, 0);
    try std.testing.expectApproxEqAbs(-@sin(controller.max_pitch), camera.transform().forward().y, tolerance);
}

test "no roll builds up, and a roll something else gave the camera is undone" {
    var camera = testCamera();
    const controller: Fly3D = .{};
    var turn: f32 = 0.37;
    for (0..500) |_| {
        controller.apply(&camera, .{ .look = .{ .x = turn, .y = turn * 0.4 } }, 0);
        turn = -turn * 0.97;
    }
    try std.testing.expectApproxEqAbs(@as(f32, 0), camera.transform().right().y, tolerance);
    var rolled = camera.transform();
    rolled.rotation = rolled.rotation.mul(.fromAxisAngle(.{ .x = 0, .y = 0, .z = 1 }, 0.5));
    camera.setTransform(rolled);
    controller.apply(&camera, .{}, 0);
    try std.testing.expectApproxEqAbs(@as(f32, 0), camera.transform().right().y, tolerance);
}

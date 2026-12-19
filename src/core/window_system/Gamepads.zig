//! What an app may ask of its gamepads beyond reading them (`Input`): their motors, as its host
//! provides them — the window system's where it runs on one, none where it runs on none (headless).
//!
//! An interface of a few entries, each taking only its context, as `Clipboard` is; its handles are the
//! ones a pad's events carry (`Input.Gamepad.Handle`).

const std = @import("std");
const boundary = @import("../boundary/boundary.zig");
const Gamepad = @import("../input/gamepad.zig");

const Gamepads = @This();

ctx: *anyopaque,
vtab: *const VTab,

/// What a call fails with, the same across a binary boundary (`core.boundary`): a pad not connected —
/// gone, or never, as every pad is to a host with none — a pad with no motors the host can drive, and a
/// strength out of its range.
pub const Error = error{ GamepadMissing, GamepadRumbleUnsupported, RumbleStrengthOutOfRange, Unexpected };

/// A pad's two motors, as most pads have them: the heavy one in the left grip, the light one in the
/// right, each from 0, still, to 1, for `duration`.
pub const Rumble = struct {
    low: f32,
    high: f32,
    duration: std.Io.Duration,
};

/// Rumble `pad` as `rumble` says, in place of any rumble it is playing.
pub fn rumble(self: Gamepads, pad: Gamepad.Handle, value: Rumble) Error!void {
    if (!(value.low >= 0 and value.low <= 1 and value.high >= 0 and value.high <= 1)) return error.RumbleStrengthOutOfRange;
    return self.vtab.rumble(self.ctx, pad, value) catch |err| return boundary.receive(Error, err);
}

/// Still `pad`'s motors.
pub fn stopRumble(self: Gamepads, pad: Gamepad.Handle) Error!void {
    return self.vtab.stop_rumble(self.ctx, pad) catch |err| return boundary.receive(Error, err);
}

/// A host's gamepads where it has none: every pad missing.
pub const none: Gamepads = .{ .ctx = undefined, .vtab = &.{ .rumble = &missingRumble, .stop_rumble = &missingStop } };

fn missingRumble(_: *anyopaque, _: Gamepad.Handle, _: Rumble) Error!void {
    return error.GamepadMissing;
}

fn missingStop(_: *anyopaque, _: Gamepad.Handle) Error!void {
    return error.GamepadMissing;
}

pub const VTab = struct {
    rumble: *const fn (*anyopaque, Gamepad.Handle, Rumble) Error!void,
    stop_rumble: *const fn (*anyopaque, Gamepad.Handle) Error!void,
};

test "a strength out of its range is refused before the host is asked, and a host with none has no pad" {
    const pad: Gamepad.Handle = .{ .value = 1 };
    try std.testing.expectError(error.RumbleStrengthOutOfRange, none.rumble(pad, .{ .low = 1.5, .high = 0, .duration = .fromMilliseconds(100) }));
    try std.testing.expectError(error.RumbleStrengthOutOfRange, none.rumble(pad, .{ .low = 0, .high = std.math.nan(f32), .duration = .fromMilliseconds(100) }));
    try std.testing.expectError(error.GamepadMissing, none.rumble(pad, .{ .low = 1, .high = 0, .duration = .fromMilliseconds(100) }));
    try std.testing.expectError(error.GamepadMissing, none.stopRumble(pad));
}

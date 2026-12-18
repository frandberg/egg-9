//! A sound read at any position between its frames: how a voice plays at its pitch and at a rate other
//! than the mixer's.

const std = @import("std");
const SoundData = @import("SoundData.zig");

/// The sound at `position`, in its own frames, by a 4-point Hermite curve through the frames either
/// side: exactly a frame's samples at a whole position, and smooth between.
pub fn frameAt(sound: *const SoundData, position: f64, looping: bool) [2]f32 {
    const whole = @floor(position);
    const index: i64 = @intFromFloat(whole);
    const t: f32 = @floatCast(position - whole);
    const before = sound.frameAt(index - 1, looping);
    const at = sound.frameAt(index, looping);
    if (t == 0) return at;
    const after = sound.frameAt(index + 1, looping);
    const next = sound.frameAt(index + 2, looping);
    return .{
        hermite(before[0], at[0], after[0], next[0], t),
        hermite(before[1], at[1], after[1], next[1], t),
    };
}

/// The Catmull-Rom curve through `x0` and `x1` at `t` between them, shaped by their neighbors.
fn hermite(xm1: f32, x0: f32, x1: f32, x2: f32, t: f32) f32 {
    const c1 = 0.5 * (x1 - xm1);
    const c2 = xm1 - 2.5 * x0 + 2 * x1 - 0.5 * x2;
    const c3 = 0.5 * (x2 - xm1) + 1.5 * (x0 - x1);
    return ((c3 * t + c2) * t + c1) * t + x0;
}

test "a whole position is the frame itself" {
    const sound: SoundData = .{ .channels = 1, .rate = 48_000, .samples = &.{ 1000, -3000, 7000, 2000 } };
    for (0..4) |i| {
        try std.testing.expectEqual(sound.frameAt(@intCast(i), false), frameAt(&sound, @floatFromInt(i), false));
    }
}

test "a looping sound read between its frames across the seam curves through the frames round it" {
    const sound: SoundData = .{ .channels = 1, .rate = 48_000, .samples = &.{ 1000, -3000, 7000, 2000 } };
    // Halfway, Catmull-Rom is (-x₋₁ + 9x₀ + 9x₁ - x₂) / 16. Halfway past the last frame, looping, the
    // four are frames 2, 3, 0 and 1: (-7000 + 18000 + 9000 + 3000) / 16 = 1437.5.
    try std.testing.expectApproxEqAbs(1437.5 / 32768.0, frameAt(&sound, 3.5, true)[0], 1e-7);
    // Halfway before the first, the same four.
    try std.testing.expectApproxEqAbs(1437.5 / 32768.0, frameAt(&sound, -0.5, true)[0], 1e-7);
    // A one-shot has silence past its last: (-7000 + 18000) / 16 = 687.5.
    try std.testing.expectApproxEqAbs(687.5 / 32768.0, frameAt(&sound, 3.5, false)[0], 1e-7);
}

test "a sine read between its frames strays from the true curve by less than its bound" {
    // A 1 kHz sine at 48 kHz, 48 frames a cycle, read every 0.37 of a frame. Catmull-Rom's error on a
    // sine of ω radians a frame is about ω⁴/96 of its amplitude: for ω = 2π/48, 3e-6 — 1e-4 leaves room
    // for the samples' own 16-bit rounding (1.5e-5 of full scale) and nothing more.
    var samples: [480]i16 = undefined;
    const omega = 2 * std.math.pi / 48.0;
    for (&samples, 0..) |*sample, i| sample.* = @intFromFloat(@round(@sin(omega * @as(f64, @floatFromInt(i))) * 16384));
    const sound: SoundData = .{ .channels = 1, .rate = 48_000, .samples = &samples };

    var worst: f64 = 0;
    var position: f64 = 2;
    while (position < 470) : (position += 0.37) {
        const truth = @sin(omega * position) * 0.5;
        worst = @max(worst, @abs(frameAt(&sound, position, false)[0] - truth));
    }
    try std.testing.expect(worst < 1e-4);
    // And not a bound any reading meets: halfway between frames, the straight line's error is 4e-4.
    try std.testing.expect(worst > 1e-7);
}

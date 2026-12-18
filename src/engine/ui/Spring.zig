//! A damped spring pulling a value toward a target: how a `Ui` moves a slot rising under the pointer
//! and a follower easing into the hand. Below a damping ratio of 1 it overshoots its target and
//! swings back, settling sooner the higher its frequency.

const std = @import("std");

const Spring = @This();

/// How fast it swings, in cycles a second, were it not damped.
frequency: f32,
/// 1 settles without overshooting, as fast as that can; below 1 overshoots, the lower the more; above
/// 1 creeps in more slowly.
damping_ratio: f32,

/// The longest a value is moved at once, in seconds: a longer step is cut into these, so a step of any
/// length moves it as a frame-rate-independent spring would.
const max_slice: f32 = 1.0 / 240.0;
/// The most slices a step is cut into: a step longer than these together moves the value no further.
const max_slices = 64;

/// Moves `value`, with its `velocity` in units a second, toward `target` over `time_step`.
pub fn step(self: Spring, value: *f32, velocity: *f32, target: f32, time_step: std.Io.Duration) void {
    const seconds: f32 = @floatCast(@as(f64, @floatFromInt(time_step.nanoseconds)) / std.time.ns_per_s);
    if (!(seconds > 0)) return;
    const slices: u32 = @intFromFloat(@min(@ceil(seconds / max_slice), max_slices));
    const slice = @min(seconds / @as(f32, @floatFromInt(slices)), max_slice);
    const omega = 2 * std.math.pi * self.frequency;
    for (0..slices) |_| {
        // Semi-implicit Euler: the velocity first, the value by the new velocity — stable at these
        // slices for any frequency a UI uses.
        velocity.* += (omega * omega * (target - value.*) - 2 * self.damping_ratio * omega * velocity.*) * slice;
        value.* += velocity.* * slice;
    }
}

const sixtieth: std.Io.Duration = .fromNanoseconds(16_666_667);

test "a spring damped at a ratio of 1 settles on its target without passing it" {
    const spring: Spring = .{ .frequency = 4, .damping_ratio = 1 };
    var value: f32 = 0;
    var velocity: f32 = 0;
    var highest: f32 = 0;
    for (0..120) |_| {
        spring.step(&value, &velocity, 1, sixtieth);
        highest = @max(highest, value);
    }
    try std.testing.expect(highest <= 1);
    try std.testing.expectApproxEqAbs(@as(f32, 1), value, 1e-3);
}

test "a spring damped below 1 overshoots its target, then settles on it" {
    const spring: Spring = .{ .frequency = 4, .damping_ratio = 0.4 };
    var value: f32 = 0;
    var velocity: f32 = 0;
    var highest: f32 = 0;
    for (0..180) |_| {
        spring.step(&value, &velocity, 1, sixtieth);
        highest = @max(highest, value);
    }
    // A ratio of 0.4 overshoots by e^(-πζ/√(1-ζ²)), a quarter of the way.
    try std.testing.expectApproxEqAbs(@exp(-std.math.pi * 0.4 / @sqrt(1 - 0.4 * 0.4)), highest - 1, 0.02);
    try std.testing.expectApproxEqAbs(@as(f32, 1), value, 1e-3);
}

test "a spring moves a value as far in one long step as in the short steps it is made of" {
    const spring: Spring = .{ .frequency = 3, .damping_ratio = 0.6 };
    var long_value: f32 = 0;
    var long_velocity: f32 = 0;
    spring.step(&long_value, &long_velocity, 1, .fromNanoseconds(4 * 16_666_667));
    var short_value: f32 = 0;
    var short_velocity: f32 = 0;
    for (0..4) |_| spring.step(&short_value, &short_velocity, 1, sixtieth);
    try std.testing.expectApproxEqAbs(short_value, long_value, 1e-3);
    // And it moved: a spring that never moves passes the line above.
    try std.testing.expect(long_value > 0.2);
}

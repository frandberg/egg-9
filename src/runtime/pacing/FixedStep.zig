//! The app's fixed step against the clock: how many steps the time since the last frame owes, how far
//! past the last step the frame is, and when the next step is due. A frame runs the steps it owes, so
//! the app's time keeps the clock's pace whatever rate frames come at — a display's, or a loop's own —
//! and draws at the fraction of a step it is past the last.

const std = @import("std");

const Duration = std.Io.Duration;
const Timestamp = std.Io.Timestamp;

const FixedStep = @This();

/// How long one step is: the app's `time_step`.
step: Duration,
/// Time passed and not yet stepped: under one step once `advance` has returned.
lag: Duration = .zero,
/// The latest time `advance` was handed; `null` before the first frame, which owes one step.
last: ?Timestamp = null,

/// The most time a frame carries: one further behind — a hitch, a stop in a debugger — drops the rest,
/// and the app's time runs slow through it rather than catching up in a burst of steps, each making the
/// next frame later still. A step longer than this carries one step.
pub const max_lag: Duration = .fromMilliseconds(100);

pub fn init(step: Duration) FixedStep {
    std.debug.assert(step.nanoseconds > 0);
    return .{ .step = step };
}

/// The steps owed at `now` — when the frame is shown — the time since the latest call added to what was
/// carried. The first call owes one, so a program's first frame updates its app before drawing it. A
/// time before the latest owes nothing and changes nothing: a frame timed by when the display shows it
/// lies ahead of the clock, and one timed by the clock after it comes earlier.
pub fn advance(self: *FixedStep, now: Timestamp) u32 {
    const last = self.last orelse {
        self.last = now;
        return 1;
    };
    if (now.nanoseconds < last.nanoseconds) return 0;
    self.last = now;
    const carried = @max(max_lag.nanoseconds, self.step.nanoseconds);
    const lag = @min(self.lag.nanoseconds + last.durationTo(now).nanoseconds, carried);
    const owed = @divFloor(lag, self.step.nanoseconds);
    self.lag = .fromNanoseconds(lag - owed * self.step.nanoseconds);
    return @intCast(owed);
}

/// How far past the last step the last `advance` left the clock, in steps: 0 up to 1, and 0 before the
/// first. What a frame drawn between steps blends by.
pub fn fraction(self: FixedStep) f32 {
    return @floatCast(@as(f64, @floatFromInt(self.lag.nanoseconds)) / @as(f64, @floatFromInt(self.step.nanoseconds)));
}

/// When the next step is owed: what a loop waits for after a frame. Only after `advance` has been called.
pub fn nextStepTime(self: FixedStep) Timestamp {
    return self.last.?.addDuration(.fromNanoseconds(self.step.nanoseconds - self.lag.nanoseconds));
}

const testing = std.testing;
const ms = Duration.fromMilliseconds;

fn at(milliseconds: i64) Timestamp {
    return Timestamp.fromNanoseconds(@as(i96, milliseconds) * std.time.ns_per_ms);
}

test "the first frame owes one step, and the next is due a step later" {
    var clock: FixedStep = .init(ms(10));
    try testing.expectEqual(1, clock.advance(at(1000)));
    try testing.expectEqual(at(1010), clock.nextStepTime());
}

test "a frame owes the whole steps passed and carries the rest to the next" {
    var clock: FixedStep = .init(ms(10));
    _ = clock.advance(at(0));
    // 25 ms: two steps, 5 carried, so 5 more owe the third.
    try testing.expectEqual(2, clock.advance(at(25)));
    try testing.expectEqual(at(30), clock.nextStepTime());
    try testing.expectEqual(0, clock.advance(at(29)));
    try testing.expectEqual(1, clock.advance(at(30)));
    // Frames faster than the step owe nothing until a step has passed.
    try testing.expectEqual(0, clock.advance(at(34)));
    try testing.expectEqual(0, clock.advance(at(38)));
    try testing.expectEqual(1, clock.advance(at(42)));
    try testing.expectEqual(at(50), clock.nextStepTime());
}

test "a frame far behind owes at most max_lag's steps and drops the rest" {
    var clock: FixedStep = .init(ms(10));
    _ = clock.advance(at(0));
    // Five seconds stalled: 100 ms carried at most, ten steps, and nothing left over.
    try testing.expectEqual(10, clock.advance(at(5000)));
    try testing.expectEqual(0, clock.advance(at(5009)));
    try testing.expectEqual(1, clock.advance(at(5010)));
}

test "a step longer than max_lag is still owed once it has passed" {
    var clock: FixedStep = .init(ms(250));
    _ = clock.advance(at(0));
    try testing.expectEqual(0, clock.advance(at(249)));
    try testing.expectEqual(1, clock.advance(at(250)));
    // A second late carries the one step and drops the rest.
    try testing.expectEqual(1, clock.advance(at(1500)));
    try testing.expectEqual(at(1750), clock.nextStepTime());
}

test "the fraction is how far past the last step the frame is, whether or not it owes one" {
    var clock: FixedStep = .init(ms(10));
    try testing.expectEqual(0, clock.fraction());
    _ = clock.advance(at(0));
    try testing.expectEqual(0, clock.fraction());
    // 25 ms: two steps, and halfway to the third.
    _ = clock.advance(at(25));
    try testing.expectEqual(0.5, clock.fraction());
    // A frame owing no step still moves on.
    try testing.expectEqual(0, clock.advance(at(27)));
    try testing.expectApproxEqAbs(@as(f32, 0.7), clock.fraction(), 1e-6);
    try testing.expectEqual(1, clock.advance(at(31)));
    try testing.expectApproxEqAbs(@as(f32, 0.1), clock.fraction(), 1e-6);
}

test "after a stall the fraction is what was kept, not what was dropped" {
    var clock: FixedStep = .init(ms(30));
    _ = clock.advance(at(0));
    // 5 s behind: 100 ms kept, three steps and a third, the rest dropped.
    try testing.expectEqual(3, clock.advance(at(5000)));
    try testing.expectApproxEqAbs(@as(f32, 1.0 / 3.0), clock.fraction(), 1e-6);
}

test "a time before the latest owes nothing and changes nothing, and the next counts from the latest" {
    var clock: FixedStep = .init(ms(10));
    _ = clock.advance(at(0));
    // A frame shown at 24 ms, then one timed by the clock at 20 ms: no step, the fraction kept.
    try testing.expectEqual(2, clock.advance(at(24)));
    try testing.expectApproxEqAbs(@as(f32, 0.4), clock.fraction(), 1e-6);
    try testing.expectEqual(0, clock.advance(at(20)));
    try testing.expectApproxEqAbs(@as(f32, 0.4), clock.fraction(), 1e-6);
    // The next frame counts from 24 ms, not from 20.
    try testing.expectEqual(1, clock.advance(at(30)));
    try testing.expectEqual(0, clock.fraction());
}

test "frames shown at a display's pace step evenly, each at its own fraction" {
    // 120 Hz frames on a 60 Hz step, each timed by when it is shown: every other frame owes a step,
    // and those between are exactly halfway.
    var clock: FixedStep = .init(.fromNanoseconds(std.time.ns_per_s / 60));
    const frame = std.time.ns_per_s / 120;
    _ = clock.advance(.fromNanoseconds(0));
    for (1..9) |index| {
        const owed = clock.advance(.fromNanoseconds(@as(i96, @intCast(index)) * frame));
        try testing.expectEqual(@as(u32, if (index % 2 == 0) 1 else 0), owed);
        try testing.expectApproxEqAbs(@as(f32, if (index % 2 == 0) 0 else 0.5), clock.fraction(), 1e-6);
    }
}

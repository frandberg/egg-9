const std = @import("std");

/// A time step as fractional seconds — what per-second rates (`speed * dt`) want.
///
/// `onUpdate` receives a `std.Io.Duration`, which is integer nanoseconds and correct for the loop's
/// own bookkeeping. Every rate an app works in is per second, though, so every app was writing the same
/// two-line conversion. Through `f64` because a nanosecond count is not exact in an `f32` mantissa past
/// about 16 ms, and the result is `f32` because that is what the maths it feeds is in.
pub fn seconds(step: std.Io.Duration) f32 {
    const nanoseconds: f64 = @floatFromInt(step.toNanoseconds());
    return @floatCast(nanoseconds / std.time.ns_per_s);
}

test "a 60 Hz step is a sixtieth of a second" {
    const step: std.Io.Duration = .fromNanoseconds(@divTrunc(std.time.ns_per_s, 60));
    try std.testing.expectApproxEqAbs(@as(f32, 1.0 / 60.0), seconds(step), 1e-7);
}

test "a whole second survives the conversion exactly" {
    try std.testing.expectEqual(@as(f32, 1.0), seconds(.fromNanoseconds(std.time.ns_per_s)));
}

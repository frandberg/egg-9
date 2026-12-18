//! Where a voice is heard between the speakers: its gain in each.

const std = @import("std");

/// A mono voice at `pan`, -1 left to 1 right, by an equal-power law: the left gain cos θ, the right
/// sin θ, θ = (pan + 1)·π/4, so their squares sum to one and the voice is as loud wherever it sits.
pub fn equalPower(pan: f32) [2]f32 {
    const angle = (pan + 1) * std.math.pi / 4;
    return .{ @cos(angle), @sin(angle) };
}

/// A stereo voice at `pan` by balance: the channel away from the pan turned down, linearly to nothing
/// at the far side, the other left as it is — so a stereo voice at 0 is its two channels unchanged.
pub fn balance(pan: f32) [2]f32 {
    return .{ @min(1, 1 - pan), @min(1, 1 + pan) };
}

test "an equal-power pan keeps the sum of its gains' squares at one, and its ends one side each" {
    for ([_]f32{ -1, -0.6, -0.25, 0, 0.3, 0.75, 1 }) |pan| {
        const gains = equalPower(pan);
        try std.testing.expectApproxEqAbs(1, gains[0] * gains[0] + gains[1] * gains[1], 1e-6);
    }
    try std.testing.expectApproxEqAbs(0, equalPower(1)[0], 1e-7);
    try std.testing.expectApproxEqAbs(0, equalPower(-1)[1], 1e-7);
    // The middle is both at √½: 3 dB down in each, as loud overall.
    try std.testing.expectApproxEqAbs(@sqrt(0.5), equalPower(0)[0], 1e-7);
    try std.testing.expectApproxEqAbs(@sqrt(0.5), equalPower(0)[1], 1e-7);
    // Right of the middle is louder on the right.
    try std.testing.expect(equalPower(0.3)[1] > equalPower(0.3)[0]);
}

test "a balance leaves both channels whole at the middle and silences one at each end" {
    try std.testing.expectEqual([2]f32{ 1, 1 }, balance(0));
    try std.testing.expectEqual([2]f32{ 0, 1 }, balance(1));
    try std.testing.expectEqual([2]f32{ 1, 0 }, balance(-1));
    try std.testing.expectEqual([2]f32{ 0.5, 1 }, balance(0.5));
}

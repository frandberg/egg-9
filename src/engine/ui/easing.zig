//! How a pose moves toward its target (`Pose`): by a damped spring, which overshoots and settles and
//! carries its speed into a target that changes on the way, or along a curve over a fixed time,
//! started again from where it is whenever its target changes.

const std = @import("std");
const Spring = @import("Spring.zig");

pub const Easing = union(enum) {
    spring: Spring,
    timed: Timed,

    /// A curve over a fixed time.
    pub const Timed = struct {
        duration: std.Io.Duration,
        curve: Curve = .ease_in_out,
    };

    /// How far along its way a timed pose is, by how far through its time it is.
    pub const Curve = enum {
        linear,
        /// Slow away, fast in: t³.
        ease_in,
        /// Fast away, slow in: 1 − (1 − t)³.
        ease_out,
        /// Slow at both ends: 3t² − 2t³.
        ease_in_out,
        /// Fast away, past its target by a tenth, and back.
        ease_out_back,

        /// How far along at `t` of its time, from 0 at 0 to 1 at 1.
        pub fn at(self: Curve, t: f32) f32 {
            const u = std.math.clamp(t, 0, 1);
            return switch (self) {
                .linear => u,
                .ease_in => u * u * u,
                .ease_out => 1 - (1 - u) * (1 - u) * (1 - u),
                .ease_in_out => u * u * (3 - 2 * u),
                .ease_out_back => back: {
                    // Robert Penner's back curve at its usual 1.70158, which overshoots by a tenth.
                    const c1: f32 = 1.70158;
                    const c3 = c1 + 1;
                    const v = u - 1;
                    break :back 1 + c3 * v * v * v + c1 * v * v;
                },
            };
        }
    };
};

test "every curve runs from its start at 0 to its end at 1" {
    for (std.enums.values(Easing.Curve)) |curve| {
        try std.testing.expectApproxEqAbs(@as(f32, 0), curve.at(0), 1e-6);
        try std.testing.expectApproxEqAbs(@as(f32, 1), curve.at(1), 1e-6);
    }
}

test "the back curve passes its end by a tenth, and the others never do" {
    var highest: [std.enums.values(Easing.Curve).len]f32 = @splat(0);
    for (0..101) |index| {
        const t = @as(f32, @floatFromInt(index)) / 100;
        for (std.enums.values(Easing.Curve), &highest) |curve, *most| most.* = @max(most.*, curve.at(t));
    }
    for (std.enums.values(Easing.Curve), highest) |curve, most| {
        if (curve == .ease_out_back) {
            try std.testing.expectApproxEqAbs(@as(f32, 1.1), most, 0.01);
        } else {
            try std.testing.expect(most <= 1 + 1e-6);
        }
    }
}

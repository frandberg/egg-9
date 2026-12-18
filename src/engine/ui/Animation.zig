//! A pose moving toward a target by an easing, one step at a time: what a `Ui` keeps for each element
//! that moves (`Pose`, `Easing`).

const std = @import("std");
const Pose = @import("Pose.zig");
const Easing = @import("easing.zig").Easing;

const Animation = @This();

/// Where it is now.
pose: Pose,
/// How fast each part moves, a second, under a spring.
velocity: Pose = still,
/// Under a curve: where it set out from, toward where, and how far through its time it is.
from: Pose,
target: Pose,
progress: f32 = 1,

const still: Pose = .{ .scale = 0, .alpha = 0 };

/// At `pose`, still.
pub fn init(pose: Pose) Animation {
    return .{ .pose = pose, .from = pose, .target = pose };
}

/// Moves it toward `target` by `easing` over `time_step`. Under a curve, a target other than the last
/// starts the curve again from where it is.
pub fn move(self: *Animation, target: Pose, easing: Easing, time_step: std.Io.Duration) void {
    switch (easing) {
        .spring => |spring| {
            spring.step(&self.pose.offset.x, &self.velocity.offset.x, target.offset.x, time_step);
            spring.step(&self.pose.offset.y, &self.velocity.offset.y, target.offset.y, time_step);
            spring.step(&self.pose.scale, &self.velocity.scale, target.scale, time_step);
            spring.step(&self.pose.rotation, &self.velocity.rotation, target.rotation, time_step);
            spring.step(&self.pose.alpha, &self.velocity.alpha, target.alpha, time_step);
            self.target = target;
        },
        .timed => |timed| {
            if (!std.meta.eql(target, self.target)) {
                self.from = self.pose;
                self.target = target;
                self.progress = 0;
            }
            const duration = timed.duration.nanoseconds;
            self.progress = if (duration <= 0) 1 else @min(self.progress + @as(f32, @floatCast(@as(f64, @floatFromInt(time_step.nanoseconds)) / @as(f64, @floatFromInt(duration)))), 1);
            self.pose = .lerp(self.from, self.target, timed.curve.at(self.progress));
            self.velocity = still;
        },
    }
}

/// Whether it has come to `target` and stays there: within a thousandth of it in every part, and
/// still — a spring no longer moving, a curve at its end.
pub fn hasArrived(self: Animation, target: Pose) bool {
    return self.pose.isNear(target, 1e-3) and self.velocity.isNear(still, 1e-2) and self.progress >= 1;
}

const sixtieth: std.Io.Duration = .fromNanoseconds(16_666_667);

test "a curve's pose is its curve's share of the way through its time, and starts again from where it is when its target changes" {
    var animation: Animation = .init(.rest);
    const easing: Easing = .{ .timed = .{ .duration = .fromNanoseconds(4 * 16_666_667), .curve = .linear } };
    const up: Pose = .{ .offset = .{ .x = 0, .y = 8 } };
    animation.move(up, easing, sixtieth);
    animation.move(up, easing, sixtieth);
    // Halfway through its time, halfway up.
    try std.testing.expectApproxEqAbs(@as(f32, 4), animation.pose.offset.y, 1e-3);
    // Sent back down from 4: a quarter of its time later, a quarter of the way down from there.
    animation.move(.rest, easing, sixtieth);
    try std.testing.expectApproxEqAbs(@as(f32, 3), animation.pose.offset.y, 1e-3);
    for (0..3) |_| animation.move(.rest, easing, sixtieth);
    try std.testing.expect(animation.hasArrived(.rest));
}

test "a spring moves every part of a pose toward its target, and has arrived only once it is still there" {
    var animation: Animation = .init(.rest);
    const easing: Easing = .{ .spring = .{ .frequency = 4, .damping_ratio = 0.5 } };
    const target: Pose = .{ .offset = .{ .x = -3, .y = 6 }, .scale = 1.5, .rotation = 0.25, .alpha = 0 };
    var passed = false;
    for (0..240) |_| {
        animation.move(target, easing, sixtieth);
        // Passing its target on the way, near it but moving: not arrived.
        if (animation.pose.offset.y > 6.5) {
            passed = true;
            try std.testing.expect(!animation.hasArrived(target));
        }
    }
    try std.testing.expect(passed);
    try std.testing.expect(animation.pose.isNear(target, 1e-3));
    try std.testing.expect(animation.hasArrived(target));
}

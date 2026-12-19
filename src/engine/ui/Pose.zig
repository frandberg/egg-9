//! How an element is drawn beside where it is laid out: moved, scaled and turned about its center, and
//! faded — what a `Ui` eases an element's drawing toward (`Style.Motion`, `Ui.animate`). Drawing
//! only: where the element is laid out, and where the pointer meets it, stay where it rests.

const math = @import("math");

const Pose = @This();

/// Points from where it rests, y up as the screen layer's: a lift of 6 is `.{ .x = 0, .y = 6 }`.
offset: math.Vec2f = .{ .x = 0, .y = 0 },
/// Its size, times its own, about its center.
scale: f32 = 1,
/// Radians counterclockwise, about its center.
rotation: f32 = 0,
/// Its opacity, times its own.
alpha: f32 = 1,

/// Where it rests: drawn as laid out.
pub const rest: Pose = .{};

/// The pose `t` of the way from `a` to `b`, each part on its own; `t` past 1 overshoots.
pub fn lerp(a: Pose, b: Pose, t: f32) Pose {
    return .{
        .offset = .{ .x = a.offset.x + (b.offset.x - a.offset.x) * t, .y = a.offset.y + (b.offset.y - a.offset.y) * t },
        .scale = a.scale + (b.scale - a.scale) * t,
        .rotation = a.rotation + (b.rotation - a.rotation) * t,
        .alpha = a.alpha + (b.alpha - a.alpha) * t,
    };
}

/// It drawn in `by` on top: moved by both offsets, scaled and faded by both, turned by both.
pub fn compose(self: Pose, by: Pose) Pose {
    return .{
        .offset = .{ .x = self.offset.x + by.offset.x, .y = self.offset.y + by.offset.y },
        .scale = self.scale * by.scale,
        .rotation = self.rotation + by.rotation,
        .alpha = self.alpha * by.alpha,
    };
}

/// Whether it is within `tolerance` of `other` in every part.
pub fn isNear(self: Pose, other: Pose, tolerance: f32) bool {
    return @abs(self.offset.x - other.offset.x) <= tolerance and @abs(self.offset.y - other.offset.y) <= tolerance and
        @abs(self.scale - other.scale) <= tolerance and @abs(self.rotation - other.rotation) <= tolerance and
        @abs(self.alpha - other.alpha) <= tolerance;
}

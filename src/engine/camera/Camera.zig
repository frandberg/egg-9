//! A camera of any kind: what a world views itself through and a renderer is handed. A tagged union
//! of the kinds and nothing else — each kind holds all it needs, what every kind has included — so a
//! kind's own API is reached through its field (`camera.orthographic.zoomBy`), and what every kind
//! has through the accessors here. One kind so far; a perspective camera is the next.

const math = @import("math");
const Orthographic = @import("Orthographic.zig");

pub const Camera = union(enum) {
    /// A 2D view: where it is, and how much of the world a target shows.
    orthographic: Orthographic,

    /// Where the camera is: its position, its turn, and its scale.
    pub fn transform(self: Camera) math.Transform2D {
        return switch (self) {
            .orthographic => |orthographic| orthographic.transform(),
        };
    }

    /// The camera moved, turned or scaled to `new_transform`.
    pub fn setTransform(self: *Camera, new_transform: math.Transform2D) void {
        switch (self.*) {
            .orthographic => |*orthographic| orthographic.setTransform(new_transform),
        }
    }
};

test "a camera's transform is its kind's, read and written" {
    const std = @import("std");
    var camera: Camera = .{ .orthographic = .init(.{ .projection = .{ .fixed_scale = 10 } }) };
    camera.setTransform(.{ .position = .{ .x = 2, .y = -1, .z = 0 } });
    try std.testing.expectEqual(@as(f32, 2), camera.transform().position.x);
    try std.testing.expectEqual(@as(f32, 2), camera.orthographic.transform().position.x);
}

//! The camera component: an entity of a scene that is a view of it, placed by its entity's transform
//! as any component is — under a parent, it moves with it. How a camera moves beyond that is the app's
//! (`Follow2D`, `PanZoom2D`, moving its entity); which camera a scene starts with is the scene's settings'
//! (`scene2d.Settings.camera`).

const std = @import("std");
const math = @import("math");
const Orthographic = @import("Orthographic.zig");
const Camera = @import("Camera.zig").Camera;

const SceneCamera = @This();

/// Which kind of camera it is, and how much of the world a target shows through it.
projection: Projection = .{ .orthographic = .{ .fixed_scale = 32 } },

/// A camera's kind, by what its kinds differ in: how the world is projected onto a target.
pub const Projection = union(enum) {
    /// An orthographic camera's (`Orthographic.Projection`).
    orthographic: Orthographic.Projection,
};

/// The camera this one gives from its entity at `world`: centred on its position, turned by its
/// rotation, and a scale above 1 showing more of the world.
pub fn placeAt(self: SceneCamera, world: math.Transform2D) Camera {
    return switch (self.projection) {
        .orthographic => |projection| .{ .orthographic = .init(.{ .projection = projection, .transform = world }) },
    };
}

test "a camera's view is centred where its entity is, at its projection" {
    const camera: SceneCamera = .{ .projection = .{ .orthographic = .{ .fixed_scale = 48 } } };
    const view = camera.placeAt(.{ .position = .{ .x = 3, .y = -2, .z = 0 }, .scale = .{ .x = 1, .y = 1 }, .rotation = 0 });
    try std.testing.expectEqual(@as(f32, 3), view.transform().position.x);
    try std.testing.expectEqual(@as(f32, -2), view.transform().position.y);
    try std.testing.expectEqual(@as(f32, 48), view.orthographic.projection.fixed_scale);
}

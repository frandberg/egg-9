//! The camera component: an entity of a scene that is a view of it, placed by its entity's transform
//! as any component is — under a parent, it moves with it. How a camera moves beyond that is the app's
//! (`Follow`, `PanZoom`, moving its entity); which camera a scene starts with is the scene's settings'
//! (`scene.Settings.camera`).

const std = @import("std");
const math = @import("math");
const Orthographic = @import("Orthographic.zig");

const SceneCamera = @This();

/// How much of the world a target shows (`Orthographic.Projection`).
projection: Orthographic.Projection = .{ .fixed_scale = 32 },

/// The view this camera gives from its entity at `world`: centred on its position, turned by its
/// rotation, and a scale above 1 showing more of the world.
pub fn placeAt(self: SceneCamera, world: math.Transform2D) Orthographic {
    return .init(.{ .projection = self.projection, .transform = world });
}

test "a camera's view is centred where its entity is, at its projection" {
    const camera: SceneCamera = .{ .projection = .{ .fixed_scale = 48 } };
    const view = camera.placeAt(.{ .position = .{ .x = 3, .y = -2, .z = 0 }, .scale = .{ .x = 1, .y = 1 }, .rotation = 0 });
    try std.testing.expectEqual(@as(f32, 3), view.transform().position.x);
    try std.testing.expectEqual(@as(f32, -2), view.transform().position.y);
    try std.testing.expectEqual(@as(f32, 48), view.projection.fixed_scale);
}

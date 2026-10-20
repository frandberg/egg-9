//! The engine's light component: a point light, at the entity's position, lighting what is drawn
//! around it. What it adds to the ambient falls from `intensity` at its centre to nothing at `radius`.

const std = @import("std");
const math = @import("math");
const Transform = @import("../../entities/entities.zig").Transform;
const PointLight = @import("LightPass.zig").PointLight;

color: math.Color = .white,
/// How much light it adds at its centre, in the scene's units: 1 lights a white sprite to white.
intensity: f32 = 1,
/// How far it reaches, in world units, before the entity's scale.
radius: f32 = 3,
/// How it fades with distance: 1 linearly, 2 quadratically — softer the higher.
falloff: f32 = 2,

/// The light this component casts for an entity at `transform`: at its position, its radius scaled by
/// the larger of its scale's axes — a light is round.
pub fn placeAt(self: @This(), transform: Transform) PointLight {
    return .{
        .position = transform.xy(),
        .color = self.color,
        .intensity = self.intensity,
        .radius = self.radius * @max(@abs(transform.scale.x), @abs(transform.scale.y)),
        .falloff = self.falloff,
    };
}

test "a light is placed at its entity and scaled by its larger axis" {
    const light: @This() = .{ .radius = 2 };
    const placed = light.placeAt(.{ .position = .{ .x = 3, .y = 4, .z = 0.5 }, .scale = .{ .x = -1, .y = 3 } });
    try std.testing.expectEqual(math.Vec2f{ .x = 3, .y = 4 }, placed.position);
    try std.testing.expectEqual(@as(f32, 6), placed.radius);
}

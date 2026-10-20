//! The engine's light component: a light at the entity's position, lighting what is drawn around it.
//! What every kind of light has — its colour and how strong it is — is here; what one kind has of its
//! own is its variant of `kind`. There is one kind so far, the point light: what it adds to the ambient
//! falls from `intensity` at its centre to nothing at its radius.
//!
//! **One component with a kind, not a component per kind**, as Unity's `Light.type`: an entity casts
//! one light, which the one-of-each rule already says, and a scene or an inspector says which kind it
//! is in the data — `"kind": { "point": … }` — rather than leaving it to be known that `light` meant a
//! point. A spot or an area light is a new variant, and `placeAt`'s switch is where it must be drawn.

const std = @import("std");
const math = @import("math");
const Transform = @import("../../entities/entities.zig").Transform;
const PointLight = @import("../Renderer2D.zig").PointLight;

color: math.Color = .white,
/// How much light it adds at its centre, in the scene's units: 1 lights a white sprite to white.
intensity: f32 = 1,
/// What kind of light it is, with what that kind has of its own.
kind: Kind = .{ .point = .{} },

pub const Kind = union(enum) {
    point: Point,
};

/// A light shining equally every way from one point, fading to nothing at its radius.
pub const Point = struct {
    /// How far it reaches, in world units, before the entity's scale.
    radius: f32 = 3,
    /// How it fades with distance: 1 linearly, 2 quadratically — softer the higher.
    falloff: f32 = 2,
};

/// The light this component casts for an entity at `transform`: at its position, a point light's
/// radius scaled by the larger of its scale's axes — a point light is round.
pub fn placeAt(self: @This(), transform: Transform) PointLight {
    return switch (self.kind) {
        .point => |point| .{
            .position = transform.xy(),
            .color = self.color,
            .intensity = self.intensity,
            .radius = point.radius * @max(@abs(transform.scale.x), @abs(transform.scale.y)),
            .falloff = point.falloff,
        },
    };
}

test "a point light is placed at its entity and scaled by its larger axis" {
    const light: @This() = .{ .kind = .{ .point = .{ .radius = 2, .falloff = 1 } } };
    const placed = light.placeAt(.{ .position = .{ .x = 3, .y = 4, .z = 0.5 }, .scale = .{ .x = -1, .y = 3 } });
    try std.testing.expectEqual(math.Vec2f{ .x = 3, .y = 4 }, placed.position);
    try std.testing.expectEqual(@as(f32, 6), placed.radius);
    try std.testing.expectEqual(@as(f32, 1), placed.falloff);
}

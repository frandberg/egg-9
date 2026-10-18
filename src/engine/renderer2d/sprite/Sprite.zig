//! The engine's standard sprite component: which sprite an authored entity draws, and its tint.
//! Where it is drawn, turned and scaled comes from the entity's `entities.Transform`; how large the art is
//! from its atlas's `pixels_per_unit`, which belongs to the art and so is not per-entity data.

const math = @import("math");
const SpriteRef = @import("SpriteRef.zig");
const Transform = @import("../../entities/entities.zig").Transform;
const Placement = @import("sprites.zig").Placement;

ref: SpriteRef,
/// Multiplied with the sprite's texels; an editor shows a colour picker for it, because it is a
/// `Color`.
tint: math.Color = .white,

/// Where `sprite.resolve` should draw this sprite for an entity at `transform`.
pub fn placement(self: @This(), transform: Transform) Placement {
    return .{
        .position = transform.position,
        .rotation = transform.rotation,
        .scale = transform.scale,
        .tint = self.tint,
    };
}

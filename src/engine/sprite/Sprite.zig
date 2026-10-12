//! The engine's standard sprite component: which sprite an authored entity draws, and its tint.
//! Where it is drawn, turned and scaled comes from the entity's `scene.Transform`; how large the art is
//! from the game's one `world_per_pixel`, which is shared by every sprite in a game and so is not
//! per-entity data.

const math = @import("math");
const SpriteRef = @import("SpriteRef.zig");
const Transform = @import("../scene/scene.zig").Transform;
const Placement = @import("placement.zig").Placement;

ref: SpriteRef,
/// Multiplied with the sprite's texels; an editor shows a colour picker for it, because it is a
/// `Color`.
tint: math.Color = .white,

/// Where `AssetSet.resolveSprite` should draw this sprite for an entity at `transform`.
pub fn placement(self: @This(), transform: Transform, world_per_pixel: f32) Placement {
    return .{
        .position = transform.position,
        .rotation = transform.rotation,
        .world_per_pixel = world_per_pixel,
        .scale = transform.scale,
        .tint = self.tint,
    };
}

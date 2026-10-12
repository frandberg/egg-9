//! The engine's standard sprite component: which sprite an authored entity draws, and its tint.
//! Where it is drawn comes from the entity's `scene.Transform`, and how large from the game's one
//! `world_per_pixel` — a scale shared by every sprite in a game is not per-entity data.

const math = @import("math");
const SpriteRef = @import("SpriteRef.zig");
const Transform = @import("../scene/scene.zig").Transform;
const Placement = @import("AtlasSet.zig").Placement;

ref: SpriteRef,
/// Multiplied with the sprite's texels; an editor shows a colour picker for it, because it is a
/// `Color`.
tint: math.Color = .white,

/// Where `AtlasSet.resolve` should draw this sprite for an entity at `transform`.
pub fn placement(self: @This(), transform: Transform, world_per_pixel: f32) Placement {
    return .{
        .position = transform.position,
        .rotation = transform.rotation,
        .world_per_pixel = world_per_pixel,
        .tint = self.tint,
    };
}

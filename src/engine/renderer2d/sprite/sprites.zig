//! Sprites: the component an authored entity draws one with (`Sprite`, naming it by `SpriteRef`), and
//! what makes it drawable — `lookup` finds one in its atlas, `resolve` builds the quad that draws it,
//! `makeQuad` is the pure half of that, and `resolveFrame` draws one frame of an atlas, what an
//! animation shows (`engine.animation`).
//!
//! A typical frame: `const quad = try sprite.resolve(&set, entity.sprite.ref,
//! entity.sprite.placeAt(world))`, kept with the live entity, then `renderer.draw(quad)`.

// `sprites.zig`, not `sprite.zig`: a case-insensitive disk takes that for `Sprite.zig`.

/// The standard sprite component: which sprite an entity draws, and its tint.
pub const Sprite = @import("Sprite.zig");
/// A sprite named in authored data: an atlas and a sprite's name in it.
pub const SpriteRef = @import("SpriteRef.zig");

const resolution = @import("resolve.zig");
pub const LoadedSprite = resolution.LoadedSprite;
pub const lookup = resolution.lookup;
pub const resolve = resolution.resolve;
pub const resolveFrame = resolution.resolveFrame;
pub const Placement = resolution.Placement;
pub const makeQuad = resolution.makeQuad;

test {
    _ = @import("Sprite.zig");
    _ = @import("SpriteRef.zig");
    _ = @import("resolve.zig");
    _ = @import("SpriteSet.zig");
}

//! Sprites: the component an authored entity draws one with (`Sprite`, naming it by `SpriteRef`), and
//! what makes it drawable — `lookup` finds one in its atlas, `resolve` builds the quad that draws it,
//! `makeQuad` is the pure half of that.
//!
//! **The renderer's, under it** (root `CLAUDE.md`, Structure): a sprite is a component the renderer
//! consumes, so it lives with the system that draws it, not at the systems' level beside it.
//!
//! **Its own namespace, apart from the asset set** whose `resolveSprite` this was: owning loaded assets
//! and turning a sprite name into a quad are two jobs, and the second needs the renderer.
//!
//! `sprites.zig`, not `sprite.zig`, beside `Sprite.zig`, because the disk this was written on does not
//! tell the two apart — as `renderer2d/tilemap/tilemaps.zig` beside `Tilemap.zig`.

/// The standard sprite component: which sprite an entity draws, and its tint.
pub const Sprite = @import("Sprite.zig");
/// A sprite named in authored data: atlas plus sprite *name*.
pub const SpriteRef = @import("SpriteRef.zig");
/// The animation component: which of the sprite's atlas animations an entity plays.
pub const SpriteAnimation = @import("SpriteAnimation.zig");
/// An animation playing — the live clock an app keeps per animated sprite.
pub const Playback = @import("Playback.zig");

const resolution = @import("resolve.zig");
pub const LoadedSprite = resolution.LoadedSprite;
pub const lookup = resolution.lookup;
pub const resolve = resolution.resolve;
pub const resolveFrame = resolution.resolveFrame;
pub const lookupAnimation = resolution.lookupAnimation;
pub const Placement = resolution.Placement;
pub const makeQuad = resolution.makeQuad;

test {
    _ = @import("Sprite.zig");
    _ = @import("SpriteRef.zig");
    _ = @import("resolve.zig");
    _ = @import("SpriteAnimation.zig");
    _ = @import("Playback.zig");
}

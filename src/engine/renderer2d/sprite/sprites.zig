//! Sprites: the component an authored entity draws one with (`Sprite`: a sprite of an atlas, named by
//! `SpriteRef`, or a whole texture — `Sprite.Source`), and what makes it drawable — `lookup` finds an
//! atlas sprite in its atlas, `resolve` builds the quad that draws a source, `makeQuad` and
//! `makeTextureQuad` are the pure halves of that, and `resolveFrame` draws one frame of an atlas, what
//! an animation shows (`engine.animation`); `makeSlicedQuads` draws an atlas sprite cut at a `Slice`, its
//! border kept and its middle stretched, over a rectangle of any size — a panel, a button, a sign.
//!
//! A typical frame: `const quad = try sprite.resolve(&set, entity.sprite.source,
//! entity.sprite.placeAt(world))`, kept with the live entity, then `renderer.draw(quad)`.

// `sprites.zig`, not `sprite.zig`: a case-insensitive disk takes that for `Sprite.zig`.

/// The standard sprite component: what an entity draws — an atlas sprite or a whole texture — and its
/// tint.
pub const Sprite = @import("Sprite.zig");
/// A sprite named in authored data: an atlas and a sprite's name in it.
pub const SpriteRef = @import("SpriteRef.zig");

const resolution = @import("resolve.zig");
pub const LoadedSprite = resolution.LoadedSprite;
pub const lookup = resolution.lookup;
pub const resolve = resolution.resolve;
pub const LookupError = resolution.LookupError;
pub const resolveFrame = resolution.resolveFrame;
pub const Placement = resolution.Placement;
pub const makeQuad = resolution.makeQuad;
pub const makeTextureQuad = resolution.makeTextureQuad;

const slicing = @import("slice.zig");
pub const Slice = slicing.Slice;
pub const SlicedQuads = slicing.SlicedQuads;
pub const makeSlicedQuads = slicing.makeSlicedQuads;

test {
    _ = @import("Sprite.zig");
    _ = @import("SpriteRef.zig");
    _ = @import("resolve.zig");
    _ = @import("slice.zig");
    _ = @import("SpriteSet.zig");
}

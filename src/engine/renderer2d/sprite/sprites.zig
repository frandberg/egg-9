//! Sprites: the component an authored entity draws one with (`Sprite`, naming it by `SpriteRef`), and
//! what makes it drawable — `lookup` finds one in its atlas, `resolve` builds the quad that draws it,
//! `makeQuad` is the pure half of that. Animation: the `SpriteAnimation` component, an animator, run
//! by an `Animator` on a `Playback` clock, and `resolveFrame`, which draws one frame.
//!
//! A typical frame: `const quad = try sprite.resolve(&set, entity.sprite.ref,
//! entity.sprite.placeAt(world))`, kept with the live entity, then `renderer.draw(quad)`.

// `sprites.zig`, not `sprite.zig`: a case-insensitive disk takes that for `Sprite.zig`.

/// The standard sprite component: which sprite an entity draws, and its tint.
pub const Sprite = @import("Sprite.zig");
/// A sprite named in authored data: an atlas and a sprite's name in it.
pub const SpriteRef = @import("SpriteRef.zig");
/// The animation component: an animator — the states a sprite plays and the transitions between them.
pub const SpriteAnimation = @import("SpriteAnimation.zig");
/// An animator playing: its state, its parameters' values and its clock. See `Animator.zig`.
pub const Animator = @import("Animator.zig");
/// Animators kept and run, each reached by a handle. See `AnimatorSet.zig`.
pub const AnimatorSet = @import("AnimatorSet.zig");
/// An animation playing — the clock under an animator.
pub const Playback = @import("Playback.zig");
/// Sprites kept and drawn, each reached by a handle. See `SpriteSet.zig`.
pub const SpriteSet = @import("SpriteSet.zig");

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
    _ = @import("SpriteSet.zig");
    _ = @import("Animator.zig");
    _ = @import("AnimatorSet.zig");
}

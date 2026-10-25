//! Animation, a system of its own: an entity's sprite animated by an animator — an asset of states,
//! parameters and transitions (`Animator`), named by the entity's `Animation` component — run as a
//! `StateMachine` per sprite, its clips resolved once (`Clip`), all kept by an `AnimatorSet`. Its one
//! result is which frame a sprite shows, which whoever owns both — a world — hands to the renderer;
//! the system names no renderer.

/// The component: which animator an entity's sprite is animated by.
pub const Animation = @import("Animation.zig");
/// An animator as authored: states, parameters and transitions.
pub const Animator = @import("Animator.zig");
/// An animator running for one sprite.
pub const StateMachine = @import("StateMachine.zig");
/// An atlas animation resolved once.
pub const Clip = @import("Clip.zig");
/// The system: a state machine per animated sprite, reached by a handle.
pub const AnimatorSet = @import("AnimatorSet.zig");

// `animations.zig`, not `animation.zig`: a case-insensitive disk takes that for `Animation.zig`.

test {
    _ = @import("Animation.zig");
    _ = @import("Animator.zig");
    _ = @import("StateMachine.zig");
    _ = @import("Clip.zig");
    _ = @import("AnimatorSet.zig");
}

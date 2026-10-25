//! The animation component: which animator an entity's sprite is animated by, and whether it plays.
//! The animator is an asset of its own (`asset.AnimatorHandle`), so entities of a kind share one.
//! Consumed by the animation system (`AnimatorSet`), which an entity's sprite's frame is the result of.

const asset = @import("asset");

/// The animator, whose states are frame tags of the sprite's atlas.
animator: asset.AnimatorHandle,
/// Off holds its first state's first frame.
playing: bool = true,

//! The engine's animation component: which of its sprite's atlas animations an entity plays. Beside a
//! `sprite` component, whose atlas it names the animation in — the frame shown replaces the sprite's
//! own name, which stays what shows when the animation cannot be found.

const utils = @import("utils");

/// The animation's name: a frame tag of the sprite's atlas (`asset.AtlasLayout.FrameTag`). Named,
/// not indexed, as a sprite is, so a re-export in another order keeps it.
name: utils.BoundedString(32),
/// How fast it plays: 1 at its frames' own durations, 2 twice as fast.
speed: f32 = 1,
/// Off holds the animation's first frame.
playing: bool = true,

//! What `registry.json` stores for a sound: nothing yet. The baked sound is `SoundClip.zig`'s; its
//! channels and rate are its source's own, which the baker reads from it.

/// Plain data, as every kind's metadata is: empty until something reads a field (`src/assets/CLAUDE.md`).
pub const MetaData = struct {};

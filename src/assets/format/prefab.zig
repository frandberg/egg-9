//! A prefab: one entity's components without a place, which a scene's entities name to take their
//! components from (`engine.scene`, which resolves them at load). The file is a scene file holding
//! exactly one entity — `scene.zig`'s envelope, the engine's components — so it has no format of its
//! own to define, parse or check here; it is copied verbatim as its own artifact, like a scene.

/// What `registry.json` stores for a prefab: nothing, as for a scene (`src/assets/CLAUDE.md`).
pub const MetaData = struct {};

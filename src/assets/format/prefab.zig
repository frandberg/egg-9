//! A prefab: one entity's components without a place, which a scene's entities name to take their
//! components from (`engine.scene`, which resolves them at load). The file is a scene file holding
//! exactly one entity — `scene.zig`'s envelope, `engine.scene`'s components — so it has no format of
//! its own to define, parse or check here; copied verbatim as its own artifact, like a scene.
//!
//! **The metadata is empty, deliberately**, as a scene's is: adding a field later is cheap, removing
//! one breaks every registry that carries it.

pub const MetaData = struct {};

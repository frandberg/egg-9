//! What `registry.json` stores for a mesh: nothing yet. The baked mesh is `MeshLayout.zig`'s, and how a
//! model's materials sample its textures is the model's own, which the baker reads from it.

/// Plain data, as every kind's metadata is: empty until something reads a field (`src/assets/CLAUDE.md`).
pub const MetaData = struct {};

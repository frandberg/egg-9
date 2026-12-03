//! What `registry.json` stores for a collision mesh: nothing yet. The baked mesh is
//! `CollisionMeshLayout.zig`'s; which of a model's edges are real is the baker's to judge, from the model.

/// Plain data, as every kind's metadata is: empty until something reads a field (`src/assets/CLAUDE.md`).
pub const MetaData = struct {};

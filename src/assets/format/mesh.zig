//! What `registry.json` stores for a mesh: how many levels of detail the baker may make of it. The baked
//! mesh is `MeshLayout.zig`'s, and how a model's materials sample its textures is the model's own, which
//! the baker reads from it.

/// Plain data, as every kind's metadata is.
pub const MetaData = struct {
    /// How many simpler levels the baker makes beside each submesh's full surface, at most: each half
    /// the triangles of the one before, until one saves too little. 0 for a mesh drawn whole at any
    /// distance — one whose silhouette an artist owns.
    max_simplified_levels: u8 = 4,
    /// Whether a submesh large enough to gain from them is cut into clusters and their hierarchy, for a
    /// renderer drawing continuous detail (`MeshLayout.Cluster`). `false` for a mesh drawn by its levels
    /// alone.
    clusters: bool = true,
};

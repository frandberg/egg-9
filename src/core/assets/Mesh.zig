//! A loaded mesh, as `Assets.mesh` hands it back: its vertices and indices on the device, its textures,
//! and the layout that says what they hold — its submeshes, their materials, each texture's sampling.

const asset = @import("asset");
const Gpu = @import("../gpu/gpu.zig");

/// A static storage buffer of `layout.vertex_count` vertices, each an `asset.MeshLayout.Vertex`, which
/// a shader reads through its address (`Gpu.Context.gpuAddress`).
vertices: Gpu.Buffer.Handle,
/// A static index buffer of the indices its submeshes' levels name — the layout's indices up to the end
/// of the last level — each a `u32`.
indices: Gpu.Buffer.Handle,
/// Its submeshes' clusters, or `null` for a mesh with none.
clusters: ?Clusters,
/// One per `layout.textures`, in its order: what a material's texture index names. Each read in its
/// texture's color space and mipped as it says.
textures: []const Gpu.Texture.Handle,
layout: *const asset.MeshLayout,

/// A static storage buffer a shader reads by address (`Gpu.Context.gpuAddress`): the layout's
/// `cluster_count` clusters (`asset.MeshLayout.Cluster`), then the layout's indices from `indices_from`
/// on — every vertex a cluster names, so a cluster's vertices start `first_index - indices_from` indices
/// past the clusters — then the layout's `cluster_triangle_count` cluster triangles
/// (`asset.MeshLayout.ClusterTriangle`).
pub const Clusters = struct {
    buffer: Gpu.Buffer.Handle,
    /// The lowest `first_index` of any cluster.
    indices_from: u32,
    /// Where the cluster triangles start in `buffer`, in bytes.
    triangles_offset: usize,
};

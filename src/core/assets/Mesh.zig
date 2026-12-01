//! A loaded mesh, as `Assets.mesh` hands it back: its vertices and indices on the device, its textures,
//! and the layout that says what they hold — its submeshes, their materials, each texture's sampling.

const asset = @import("asset");
const Gpu = @import("../gpu/gpu.zig");

/// A static storage buffer of `layout.vertex_count` vertices, each an `asset.MeshLayout.Vertex`, which
/// a shader reads through its address (`Gpu.Context.gpuAddress`).
vertices: Gpu.Buffer.Handle,
/// A static index buffer of `layout.index_count` indices, each a `u32`.
indices: Gpu.Buffer.Handle,
/// One per `layout.textures`, in its order: what a material's texture index names. Each read in its
/// texture's colour space and mipped as it says.
textures: []const Gpu.Texture.Handle,
layout: *const asset.MeshLayout,

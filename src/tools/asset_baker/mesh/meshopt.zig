//! meshoptimizer's functions the mesh bake calls (MIT, `build.zig.zon`'s `meshoptimizer`), declared by
//! hand from its `meshoptimizer.h`: plain C over pointers, counts and floats, so no shim stands between
//! (`src/tools/asset_baker/CLAUDE.md`). Each takes egg-9's vertex, whose position is its first twelve
//! bytes, as the library reads one.

const asset = @import("asset");

const Vertex = asset.MeshLayout.Vertex;

/// `indices`' triangles reordered so a vertex is used again while the GPU still has it (Forsyth's).
pub fn optimizeVertexCache(destination: []u32, indices: []const u32, vertex_count: usize) void {
    meshopt_optimizeVertexCache(destination.ptr, indices.ptr, indices.len, vertex_count);
}

/// `indices`' triangles reordered so nearer ones tend to come first, giving up to `threshold` of the
/// vertex cache's hits for it; run after `optimizeVertexCache`, on its result.
pub fn optimizeOverdraw(destination: []u32, indices: []const u32, vertices: []const Vertex, threshold: f32) void {
    meshopt_optimizeOverdraw(destination.ptr, indices.ptr, indices.len, @ptrCast(vertices.ptr), vertices.len, @sizeOf(Vertex), threshold);
}

/// `vertices` written into `destination` in the order `indices` first use them, `indices` remapped to
/// match, and the vertices none uses dropped: how many are left.
pub fn optimizeVertexFetch(destination: []Vertex, indices: []u32, vertices: []const Vertex) usize {
    return meshopt_optimizeVertexFetch(destination.ptr, indices.ptr, indices.len, vertices.ptr, vertices.len, @sizeOf(Vertex));
}

extern fn meshopt_optimizeVertexCache(destination: [*]u32, indices: [*]const u32, index_count: usize, vertex_count: usize) void;
extern fn meshopt_optimizeOverdraw(destination: [*]u32, indices: [*]const u32, index_count: usize, vertex_positions: [*]const f32, vertex_count: usize, vertex_positions_stride: usize, threshold: f32) void;
extern fn meshopt_optimizeVertexFetch(destination: *anyopaque, indices: [*]u32, index_count: usize, vertices: *const anyopaque, vertex_count: usize, vertex_size: usize) usize;

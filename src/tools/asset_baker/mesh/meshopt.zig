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

/// What `simplify` keeps or lets go of.
pub const SimplifyOptions = packed struct(c_uint) {
    /// Vertices on the mesh's open edges stay where they are, so what borders it does not crack from it.
    lock_border: bool = false,
    /// `indices` use a few of the vertices: what is not used is not looked at.
    sparse: bool = false,
    /// The error is in the mesh's own units, not a share of its extent.
    error_absolute: bool = false,
    _: u29 = 0,
};

/// `indices`' triangles simplified toward `target_index_count` indices into `destination` (at least as
/// long as `indices`), keeping the surface's position and the attributes `weights` give weight to — read
/// from each vertex at `attributes_offset`, one float each, contiguous — without straying past
/// `target_error`. How many indices it wrote, and in `result_error` how far it strayed.
pub fn simplify(destination: []u32, indices: []const u32, vertices: []const Vertex, comptime attributes_offset: usize, weights: []const f32, target_index_count: usize, target_error: f32, options: SimplifyOptions, result_error: *f32) usize {
    const base: [*]const u8 = @ptrCast(vertices.ptr);
    const attributes: [*]const f32 = @ptrCast(@alignCast(base + attributes_offset));
    return meshopt_simplifyWithAttributes(destination.ptr, indices.ptr, indices.len, @ptrCast(vertices.ptr), vertices.len, @sizeOf(Vertex), attributes, @sizeOf(Vertex), weights.ptr, weights.len, null, target_index_count, target_error, @bitCast(options), result_error);
}

extern fn meshopt_optimizeVertexCache(destination: [*]u32, indices: [*]const u32, index_count: usize, vertex_count: usize) void;
extern fn meshopt_optimizeOverdraw(destination: [*]u32, indices: [*]const u32, index_count: usize, vertex_positions: [*]const f32, vertex_count: usize, vertex_positions_stride: usize, threshold: f32) void;
extern fn meshopt_simplifyWithAttributes(destination: [*]u32, indices: [*]const u32, index_count: usize, vertex_positions: [*]const f32, vertex_count: usize, vertex_positions_stride: usize, vertex_attributes: [*]const f32, vertex_attributes_stride: usize, attribute_weights: [*]const f32, attribute_count: usize, vertex_lock: ?[*]const u8, target_index_count: usize, target_error: f32, options: c_uint, result_error: ?*f32) usize;
extern fn meshopt_optimizeVertexFetch(destination: *anyopaque, indices: [*]u32, index_count: usize, vertices: *const anyopaque, vertex_count: usize, vertex_size: usize) usize;

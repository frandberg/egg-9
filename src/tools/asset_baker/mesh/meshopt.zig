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

/// meshoptimizer's cluster level-of-detail builder (`demo/clusterlod.h`, compiled in `clusterlod.cpp`):
/// its structs as it lays them out, checked against its own sizes by a test.
pub const clod = struct {
    pub const Config = extern struct {
        max_vertices: usize,
        min_triangles: usize,
        max_triangles: usize,
        partition_spatial: bool,
        partition_sort: bool,
        partition_size: usize,
        cluster_spatial: bool,
        cluster_fill_weight: f32,
        cluster_split_factor: f32,
        simplify_ratio: f32,
        simplify_threshold: f32,
        simplify_error_merge_previous: f32,
        simplify_error_merge_additive: f32,
        simplify_error_factor_sloppy: f32,
        simplify_error_edge_limit: f32,
        simplify_error_clamped: bool,
        simplify_permissive: bool,
        simplify_fallback_permissive: bool,
        simplify_fallback_sloppy: bool,
        simplify_regularize: bool,
        simplify_preserve_folds: bool,
        simplify_dilate_borders: bool,
        optimize_bounds: bool,
        optimize_clusters: bool,
        optimize_clusters_level: c_int,
    };

    pub const Mesh = extern struct {
        indices: [*]const u32,
        index_count: usize,
        vertex_count: usize,
        vertex_positions: [*]const f32,
        vertex_positions_stride: usize,
        vertex_attributes: ?[*]const f32,
        vertex_attributes_stride: usize,
        vertex_lock: ?[*]const u8 = null,
        attribute_weights: ?[*]const f32,
        attribute_count: usize,
        attribute_protect_mask: c_uint,
    };

    pub const Bounds = extern struct {
        center: [3]f32,
        radius: f32,
        @"error": f32,
    };

    pub const Cluster = extern struct {
        /// The group it was simplified from, `-1` for the full surface's own.
        refined: c_int,
        bounds: Bounds,
        indices: [*]const u32,
        index_count: usize,
        vertex_count: usize,
    };

    pub const Group = extern struct {
        depth: c_int,
        /// What simplifying this group gave: its sphere and error, `floatMax` for one never simplified.
        simplified: Bounds,
    };

    /// Called for each group as it is made, its clusters with it; what it returns is the group's id,
    /// which a cluster simplified from it names (`Cluster.refined`).
    pub const Output = *const fn (context: ?*anyopaque, group: Group, clusters: [*]const Cluster, count: usize) callconv(.c) c_int;

    pub extern fn clodDefaultConfig(max_triangles: usize) Config;
    pub extern fn clodBuild(config: Config, mesh: Mesh, context: ?*anyopaque, output: Output) void;
    extern fn egg9_clod_sizes(which: usize) usize;
};

// A declaration out of step with the header reads every field after the first difference wrong.
test "the cluster builder's structs are declared as the library lays them out" {
    inline for (.{ clod.Config, clod.Mesh, clod.Bounds, clod.Cluster, clod.Group }, 0..) |T, which| {
        try @import("std").testing.expectEqual(@sizeOf(T), clod.egg9_clod_sizes(which));
    }
}

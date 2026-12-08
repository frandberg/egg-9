//! A mesh baked from a model file: its vertices and indices in one binary buffer beside this file, the
//! submeshes that index ranges of it — each a run per level of detail, all over its vertices — each drawn
//! in one of its materials, and the texture pages those name, beside it too. What `asset_baker mesh` writes and the loader reads — the one definition both go
//! through, as `FontLayout.zig` is for fonts.
//!
//! **In egg-9's space**: left-handed, +x right, +y up, +z forward, in meters, the model's nodes' placements
//! already applied. A triangle's front is where its vertices go round counterclockwise seen from in front —
//! so, written component-wise as a shader computes it, `cross(b - a, c - a)` points into the surface,
//! against its normal.
//!
//! **A mesh owns its pages and its buffer**, named beside this file as a font's page is (`pages.zig`): one
//! registry entry is one asset with one lifetime.

const std = @import("std");
const envelope = @import("envelope.zig");
const pages = @import("pages.zig");
const texture = @import("texture.zig");

pub const format_name = "egg9.mesh";
pub const format_version = 4;

const MeshLayout = @This();

/// The binary file, relative to the directory holding this file: `vertex_count` vertices (`Vertex`),
/// then `index_count` indices, each a little-endian `u32`, then `cluster_count` clusters (`Cluster`),
/// then `cluster_triangle_count` of their triangles (`ClusterTriangle`).
buffer: []const u8,
vertex_count: u32,
/// Every level's indices, every three a triangle, and every cluster's vertices.
index_count: u32,
/// Every submesh's clusters, together.
cluster_count: u32 = 0,
/// Every cluster's triangles, together.
cluster_triangle_count: u32 = 0,
/// The box around every vertex.
bounds: Bounds,
/// What is drawn: each a run of indices in one material. At least one.
submeshes: []const Submesh,
materials: []const Material,
textures: []const Texture = &.{},

/// One vertex, as the buffer holds it and a shader reads it: three 16-byte rows, so it is laid out the
/// same in a `std430` buffer, where a `vec3` would take 16 bytes of its own.
pub const Vertex = extern struct {
    position: [3]f32,
    u: f32,
    normal: [3]f32,
    v: f32,
    /// The direction the texture's +u runs across the surface, and in `w` the sign that makes
    /// `cross(normal, tangent.xyz) * w` the direction its normal map's +y — green — points across it:
    /// up the image, toward -v, as glTF's normal textures are drawn.
    tangent: [4]f32,

    comptime {
        std.debug.assert(@sizeOf(Vertex) == 48);
        std.debug.assert(@offsetOf(Vertex, "normal") == 16);
        std.debug.assert(@offsetOf(Vertex, "tangent") == 32);
    }
};

pub const Bounds = struct {
    min: [3]f32,
    max: [3]f32,
};

pub const Submesh = struct {
    /// Its triangles at each level of detail, the full surface first, each with fewer triangles than the
    /// one before and straying from the full surface no less. At least one. All index the same
    /// vertices, so a simpler level costs its indices alone.
    levels: []const Level,
    /// Which of `materials` it is drawn in.
    material: u32,
    bounds: Bounds,
    /// Its full surface cut into clusters and their simplified clusters, a hierarchy a renderer picks a
    /// cut of each frame (`Cluster`): a run of the buffer's clusters. `null` for a submesh too small to
    /// gain from them.
    clusters: ?Clusters = null,
};

/// A run of the buffer's clusters.
pub const Clusters = struct {
    first: u32,
    count: u32,
};

/// The most triangles a cluster holds.
pub const cluster_max_triangles = 128;
/// The most vertices a cluster's triangles use.
pub const cluster_max_vertices = 128;

/// One cluster of a submesh's hierarchy, as the buffer holds it and a shader reads it: five 16-byte
/// rows. Its vertices are a run of the indices, each naming one of the mesh's, no more than
/// `cluster_max_vertices`; its triangles a run of the cluster triangles, no more than
/// `cluster_max_triangles`, each corner one of its own vertices — so a renderer transforms each vertex a
/// cluster's triangles share once. A renderer draws a cluster
/// when its own deviation spans no more than it allows on screen and its parent's — what simplifying the
/// group it is in gave — spans more: a cut through the hierarchy covering the surface once, with no
/// crack, wherever it falls. Spheres and deviations are in the mesh's own units, as a level's are.
pub const Cluster = extern struct {
    /// The sphere round its triangles: center and radius, for culling.
    bounds: [4]f32,
    /// The sphere its own deviation is measured over — its triangles' for a cluster of the full surface,
    /// whose deviation is 0, else the group it was simplified from.
    sphere: [4]f32,
    /// The sphere its parent's deviation is measured over.
    parent_sphere: [4]f32,
    deviation: f32,
    /// `floatMax` where nothing was simplified from its group: drawn however far away.
    parent_deviation: f32,
    /// Its vertices: the first's place among the indices, and how many.
    first_index: u32,
    vertex_count: u32,
    /// Its triangles: the first's place among the cluster triangles, and how many.
    first_triangle: u32,
    triangle_count: u32,
    _padding: [2]u32 = .{ 0, 0 },

    comptime {
        std.debug.assert(@sizeOf(Cluster) == 80);
        std.debug.assert(@offsetOf(Cluster, "first_index") == 56);
        std.debug.assert(@offsetOf(Cluster, "triangle_count") == 68);
    }
};

/// A cluster's triangle, as the buffer holds it and a shader reads it, a little-endian `u32`: its three
/// corners, each a place among its cluster's vertices, wound as the mesh's triangles are, then a zero.
pub const ClusterTriangle = [4]u8;

/// A submesh's triangles at one level of detail.
pub const Level = struct {
    /// Its first index's place among the indices, and how many it has: a multiple of three, more than
    /// none.
    first_index: u32,
    index_count: u32,
    /// How far at most its surface strays from the full one, in the mesh's own units: 0 for the full
    /// surface, the first level. What a renderer measures on screen to choose a level by.
    deviation: f32 = 0,
};

/// How a surface reflects light: glTF's metallic-roughness model, each factor multiplied by its
/// texture's where it has one.
pub const Material = struct {
    /// Linear color and alpha.
    base_color: [4]f32 = .{ 1, 1, 1, 1 },
    /// 0 a dielectric, 1 a metal.
    metallic: f32 = 1,
    /// 0 a mirror, 1 fully rough.
    roughness: f32 = 1,
    /// Light the surface gives off, linear.
    emissive: [3]f32 = .{ 0, 0, 0 },
    alpha: Alpha = .@"opaque",
    /// Below this the surface is not drawn, for `.mask`.
    alpha_cutoff: f32 = 0.5,
    /// Drawn from behind as from in front, its normal turned to face the viewer.
    double_sided: bool = false,
    /// Each `textures` index, or `null` for none.
    base_color_texture: ?u32 = null,
    /// Roughness in green, metallic in blue, as glTF packs them.
    metallic_roughness_texture: ?u32 = null,
    /// Tangent-space normals, +z out of the surface.
    normal_texture: ?u32 = null,
    normal_scale: f32 = 1,
    /// Ambient occlusion in red.
    occlusion_texture: ?u32 = null,
    occlusion_strength: f32 = 1,
    emissive_texture: ?u32 = null,
};

/// How a surface's alpha decides what is drawn. Blended surfaces are not supported: the baker refuses
/// them by name.
pub const Alpha = enum {
    /// Every fragment drawn, alpha ignored.
    @"opaque",
    /// A fragment drawn only where alpha reaches `alpha_cutoff`.
    mask,
};

/// A texture page beside the layout, as its materials sample it.
pub const Texture = struct {
    page: []const u8,
    /// sRGB for color — a base color, an emissive — and linear for data — normals, occlusion,
    /// metallic and roughness.
    color_space: texture.ColorSpace,
    filter: texture.Filter = .linear,
    wrap_u: Wrap = .repeat,
    wrap_v: Wrap = .repeat,
    mipmaps: bool = true,
};

/// What sampling does past a texture's edge.
pub const Wrap = enum { repeat, mirrored_repeat, clamp_to_edge };

/// What `validate` refuses.
pub const ValidateError = error{
    MeshPageNotBeside,
    MeshWithoutSubmeshes,
    MeshIndexCountNotTriangles,
    MeshSubmeshOutOfRange,
    MeshLevelsEmpty,
    MeshLevelsInvalid,
    MeshClustersOutOfRange,
    MeshMaterialOutOfRange,
    MeshTextureOutOfRange,
    MeshValuesInvalid,
};

/// What `parse` fails with: the JSON, a file of another format or version, and `ValidateError`.
pub const ParseError = std.json.ParseError(std.json.Scanner) || std.json.ParseFromValueError || error{ MeshFileUnrecognized, MeshVersionUnsupported } || ValidateError;

/// Every string and slice is owned by `allocator` — pass an arena.
pub fn parse(allocator: std.mem.Allocator, bytes: []const u8) ParseError!MeshLayout {
    const root = try std.json.parseFromSliceLeaky(std.json.Value, allocator, bytes, .{});
    _ = envelope.checkEnvelope(root, format_name, format_version) catch |err| return switch (err) {
        error.OtherFormat => error.MeshFileUnrecognized,
        error.VersionUnsupported => error.MeshVersionUnsupported,
    };
    const layout = try std.json.parseFromValueLeaky(MeshLayout, allocator, root, .{ .ignore_unknown_fields = true });
    try layout.validate();
    return layout;
}

pub fn validate(self: MeshLayout) ValidateError!void {
    if (!isPage(self.buffer)) return error.MeshPageNotBeside;
    for (self.textures) |page| if (!isPage(page.page)) return error.MeshPageNotBeside;
    if (self.submeshes.len == 0) return error.MeshWithoutSubmeshes;
    if (!isBounds(self.bounds)) return error.MeshValuesInvalid;
    for (self.submeshes) |submesh| {
        if (submesh.levels.len == 0) return error.MeshLevelsEmpty;
        for (submesh.levels, 0..) |level, index| {
            if (level.index_count == 0 or level.index_count % 3 != 0) return error.MeshIndexCountNotTriangles;
            if (level.first_index > self.index_count or level.index_count > self.index_count - level.first_index) return error.MeshSubmeshOutOfRange;
            if (!std.math.isFinite(level.deviation)) return error.MeshValuesInvalid;
            // The full surface, then each simpler and straying no less.
            const before = if (index == 0) null else submesh.levels[index - 1];
            const ordered = if (before) |finer| level.index_count < finer.index_count and level.deviation >= finer.deviation else level.deviation == 0;
            if (!ordered) return error.MeshLevelsInvalid;
        }
        if (submesh.material >= self.materials.len) return error.MeshMaterialOutOfRange;
        if (!isBounds(submesh.bounds)) return error.MeshValuesInvalid;
        if (submesh.clusters) |run| if (run.count == 0 or run.first > self.cluster_count or run.count > self.cluster_count - run.first) return error.MeshClustersOutOfRange;
    }
    for (self.materials) |material| {
        inline for (.{ "base_color_texture", "metallic_roughness_texture", "normal_texture", "occlusion_texture", "emissive_texture" }) |slot| {
            if (@field(material, slot)) |index| if (index >= self.textures.len) return error.MeshTextureOutOfRange;
        }
        const factors = material.base_color ++ material.emissive ++ [_]f32{ material.metallic, material.roughness, material.alpha_cutoff, material.normal_scale, material.occlusion_strength };
        for (factors) |factor| if (!std.math.isFinite(factor)) return error.MeshValuesInvalid;
    }
}

/// A page name beside the layout, and not empty.
fn isPage(name: []const u8) bool {
    return name.len > 0 and pages.isBeside(name);
}

fn isBounds(bounds: Bounds) bool {
    for (bounds.min, bounds.max) |low, high| {
        if (!std.math.isFinite(low) or !std.math.isFinite(high) or low > high) return false;
    }
    return true;
}

/// What `validateBuffer` refuses: a buffer not the size its counts make, an index naming no vertex, and a
/// cluster of no vertices or triangles or more than it may hold, whose vertices are past the indices or
/// triangles past the cluster triangles, a corner naming none of its vertices, or whose values are no
/// numbers or stray more than its parent's.
pub const BufferError = error{ MeshBufferSizeMismatch, MeshIndexOutOfRange, MeshClusterInvalid };

/// Whether `bytes`, the buffer file, holds what this layout says — the size its counts make, every
/// index below the vertex count, and every cluster's runs inside the buffer and its corners among its
/// vertices. Checked before the buffer reaches a device: a shader pulling a vertex by an index past the
/// end reads outside the buffer, which nothing on the device catches.
pub fn validateBuffer(self: MeshLayout, bytes: []const u8) BufferError!void {
    const vertex_bytes = @as(usize, self.vertex_count) * @sizeOf(Vertex);
    const index_bytes_len = @as(usize, self.index_count) * @sizeOf(u32);
    if (bytes.len != self.bufferSize()) return error.MeshBufferSizeMismatch;
    var index_bytes = bytes[vertex_bytes..][0..index_bytes_len];
    while (index_bytes.len > 0) : (index_bytes = index_bytes[4..]) {
        if (std.mem.readInt(u32, index_bytes[0..4], .little) >= self.vertex_count) return error.MeshIndexOutOfRange;
    }
    const cluster_bytes_len = @as(usize, self.cluster_count) * @sizeOf(Cluster);
    var cluster_bytes = bytes[vertex_bytes + index_bytes_len ..][0..cluster_bytes_len];
    const triangles: []align(1) const ClusterTriangle = std.mem.bytesAsSlice(ClusterTriangle, bytes[vertex_bytes + index_bytes_len + cluster_bytes_len ..]);
    while (cluster_bytes.len > 0) : (cluster_bytes = cluster_bytes[@sizeOf(Cluster)..]) {
        var cluster: Cluster = undefined;
        @memcpy(std.mem.asBytes(&cluster), cluster_bytes[0..@sizeOf(Cluster)]);
        const values = cluster.bounds ++ cluster.sphere ++ cluster.parent_sphere ++ [_]f32{ cluster.deviation, cluster.parent_deviation };
        for (values) |value| if (!std.math.isFinite(value)) return error.MeshClusterInvalid;
        if (cluster.vertex_count == 0 or cluster.vertex_count > cluster_max_vertices or cluster.first_index > self.index_count or cluster.vertex_count > self.index_count - cluster.first_index) return error.MeshClusterInvalid;
        if (cluster.triangle_count == 0 or cluster.triangle_count > cluster_max_triangles or cluster.first_triangle > triangles.len or cluster.triangle_count > triangles.len - cluster.first_triangle) return error.MeshClusterInvalid;
        for (triangles[cluster.first_triangle..][0..cluster.triangle_count]) |triangle| {
            if (triangle[0] >= cluster.vertex_count or triangle[1] >= cluster.vertex_count or triangle[2] >= cluster.vertex_count or triangle[3] != 0) return error.MeshClusterInvalid;
        }
        if (cluster.deviation > cluster.parent_deviation) return error.MeshClusterInvalid;
    }
}

/// The size of the buffer this layout's counts make: its vertices, its indices, its clusters, then their
/// triangles — what a reader reads one byte past, to tell a longer file from one of the right size.
pub fn bufferSize(self: MeshLayout) usize {
    return @as(usize, self.vertex_count) * @sizeOf(Vertex) + @as(usize, self.index_count) * @sizeOf(u32) + @as(usize, self.cluster_count) * @sizeOf(Cluster) + @as(usize, self.cluster_triangle_count) * @sizeOf(ClusterTriangle);
}

/// The file, envelope first — what the baker writes, and `parse` reads back unchanged.
pub fn write(self: MeshLayout, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    const File = struct {
        format: []const u8 = format_name,
        version: u32 = format_version,
        buffer: []const u8,
        vertex_count: u32,
        index_count: u32,
        cluster_count: u32,
        cluster_triangle_count: u32,
        bounds: Bounds,
        submeshes: []const Submesh,
        materials: []const Material,
        textures: []const Texture,
    };
    const file: File = .{
        .buffer = self.buffer,
        .vertex_count = self.vertex_count,
        .index_count = self.index_count,
        .cluster_count = self.cluster_count,
        .cluster_triangle_count = self.cluster_triangle_count,
        .bounds = self.bounds,
        .submeshes = self.submeshes,
        .materials = self.materials,
        .textures = self.textures,
    };
    try std.json.Stringify.value(file, .{ .whitespace = .indent_1, .emit_null_optional_fields = false }, writer);
}

const unit_bounds: Bounds = .{ .min = .{ -1, 0, -1 }, .max = .{ 1, 0, 1 } };

/// A quad of two triangles in one textured, normal-mapped material.
fn testLayout() MeshLayout {
    return .{
        .buffer = "quad.bin",
        .vertex_count = 4,
        .index_count = 9,
        .bounds = unit_bounds,
        // The quad, then one of its triangles: a level of detail.
        .submeshes = &.{.{ .levels = &.{ .{ .first_index = 0, .index_count = 6 }, .{ .first_index = 6, .index_count = 3, .deviation = 0.5 } }, .material = 0, .bounds = unit_bounds }},
        .materials = &.{.{ .base_color = .{ 1, 0.5, 0.25, 1 }, .metallic = 0, .roughness = 0.75, .base_color_texture = 0, .normal_texture = 1, .alpha = .mask }},
        .textures = &.{
            .{ .page = "quad_color.png", .color_space = .srgb },
            .{ .page = "quad_normal.png", .color_space = .linear, .wrap_u = .clamp_to_edge },
        },
    };
}

/// A buffer for `testLayout`: four vertices, then the nine indices.
fn testBuffer(indices: [9]u32) [4 * @sizeOf(Vertex) + 9 * 4]u8 {
    var bytes: [4 * @sizeOf(Vertex) + 9 * 4]u8 = @splat(0);
    for (indices, 0..) |index, at| std.mem.writeInt(u32, bytes[4 * @sizeOf(Vertex) + at * 4 ..][0..4], index, .little);
    return bytes;
}

test "a mesh layout writes and parses back the same" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var written: std.Io.Writer.Allocating = .init(arena.allocator());
    try testLayout().write(&written.writer);

    const parsed = try parse(arena.allocator(), written.written());
    var rewritten: std.Io.Writer.Allocating = .init(arena.allocator());
    try parsed.write(&rewritten.writer);
    try std.testing.expectEqualStrings(written.written(), rewritten.written());
    try std.testing.expectEqual(Alpha.mask, parsed.materials[0].alpha);
    try std.testing.expectEqual(@as(?u32, 1), parsed.materials[0].normal_texture);
    try std.testing.expectEqual(@as(?u32, null), parsed.materials[0].emissive_texture);
    try std.testing.expectEqual(Wrap.clamp_to_edge, parsed.textures[1].wrap_u);
}

test "a file that is not a mesh, or of another version, is refused by name" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.MeshFileUnrecognized, parse(arena.allocator(), "{\"format\":\"egg9.font\",\"version\":1}"));
    try std.testing.expectError(error.MeshVersionUnsupported, parse(arena.allocator(), "{\"format\":\"egg9.mesh\",\"version\":3}"));
    try std.testing.expectError(error.MeshVersionUnsupported, parse(arena.allocator(), "{\"format\":\"egg9.mesh\",\"version\":5}"));
}

test "each thing a layout must keep is refused by name when it is broken" {
    var layout = testLayout();
    layout.buffer = "../quad.bin";
    try std.testing.expectError(error.MeshPageNotBeside, layout.validate());
    layout = testLayout();
    layout.textures = &.{.{ .page = "/abs/quad.png", .color_space = .srgb }};
    try std.testing.expectError(error.MeshPageNotBeside, layout.validate());
    layout = testLayout();
    layout.submeshes = &.{};
    try std.testing.expectError(error.MeshWithoutSubmeshes, layout.validate());
    layout = testLayout();
    layout.submeshes = &.{.{ .levels = &.{.{ .first_index = 0, .index_count = 4 }}, .material = 0, .bounds = unit_bounds }};
    try std.testing.expectError(error.MeshIndexCountNotTriangles, layout.validate());
    layout = testLayout();
    layout.submeshes = &.{.{ .levels = &.{.{ .first_index = 6, .index_count = 6 }}, .material = 0, .bounds = unit_bounds }};
    try std.testing.expectError(error.MeshSubmeshOutOfRange, layout.validate());
    layout = testLayout();
    layout.submeshes = &.{.{ .levels = &.{ .{ .first_index = 0, .index_count = 6 }, .{ .first_index = 6, .index_count = 6, .deviation = 0.5 } }, .material = 0, .bounds = unit_bounds }};
    try std.testing.expectError(error.MeshSubmeshOutOfRange, layout.validate());
    layout = testLayout();
    layout.submeshes = &.{.{ .levels = &.{}, .material = 0, .bounds = unit_bounds }};
    try std.testing.expectError(error.MeshLevelsEmpty, layout.validate());
    // A first level that strays, a simpler one of as many triangles, and one straying less than the
    // finer one before it.
    for ([_][2]Level{
        .{ .{ .first_index = 0, .index_count = 6, .deviation = 0.1 }, .{ .first_index = 6, .index_count = 3, .deviation = 0.5 } },
        .{ .{ .first_index = 0, .index_count = 3 }, .{ .first_index = 6, .index_count = 3, .deviation = 0.5 } },
        .{ .{ .first_index = 0, .index_count = 6 }, .{ .first_index = 6, .index_count = 3, .deviation = -0.5 } },
    }) |levels| {
        layout = testLayout();
        layout.submeshes = &.{.{ .levels = &levels, .material = 0, .bounds = unit_bounds }};
        try std.testing.expectError(error.MeshLevelsInvalid, layout.validate());
    }
    layout = testLayout();
    layout.submeshes = &.{.{ .levels = &.{.{ .first_index = 0, .index_count = 6, .deviation = std.math.inf(f32) }}, .material = 0, .bounds = unit_bounds }};
    try std.testing.expectError(error.MeshValuesInvalid, layout.validate());
    layout = testLayout();
    layout.submeshes = &.{.{ .levels = &.{.{ .first_index = 0, .index_count = 6 }}, .material = 1, .bounds = unit_bounds }};
    try std.testing.expectError(error.MeshMaterialOutOfRange, layout.validate());
    layout = testLayout();
    layout.materials = &.{.{ .occlusion_texture = 2 }};
    try std.testing.expectError(error.MeshTextureOutOfRange, layout.validate());
    layout = testLayout();
    layout.materials = &.{.{ .roughness = std.math.nan(f32) }};
    try std.testing.expectError(error.MeshValuesInvalid, layout.validate());
    layout = testLayout();
    layout.bounds = .{ .min = .{ 1, 0, 0 }, .max = .{ 0, 0, 0 } };
    try std.testing.expectError(error.MeshValuesInvalid, layout.validate());
}

test "a buffer is the size its counts make, and every index names a vertex" {
    const layout = testLayout();
    try layout.validateBuffer(&testBuffer(.{ 0, 1, 2, 2, 3, 0, 0, 1, 2 }));
    // The last vertex is 3: an index of 4 names none.
    try std.testing.expectError(error.MeshIndexOutOfRange, layout.validateBuffer(&testBuffer(.{ 0, 1, 2, 2, 4, 0, 0, 1, 2 })));
    const whole = testBuffer(.{ 0, 1, 2, 2, 3, 0, 0, 1, 2 });
    try std.testing.expectError(error.MeshBufferSizeMismatch, layout.validateBuffer(whole[0 .. whole.len - 4]));
}

// A cluster's run past the indices or the cluster triangles, or a corner past its vertices, is a draw
// reading past them on the device, where nothing reports it; one straying more than its parent breaks
// the cut a renderer picks, which assumes each cluster strays no more than what it was simplified into.
test "a submesh's clusters lie in the buffer's, each its runs in the buffer, its corners among its vertices and its deviation within its parent's" {
    var layout = testLayout();
    layout.cluster_count = 1;
    layout.cluster_triangle_count = 2;
    layout.submeshes = &.{.{ .levels = &.{.{ .first_index = 0, .index_count = 6 }}, .material = 0, .bounds = unit_bounds, .clusters = .{ .first = 0, .count = 1 } }};
    try layout.validate();
    layout.submeshes = &.{.{ .levels = &.{.{ .first_index = 0, .index_count = 6 }}, .material = 0, .bounds = unit_bounds, .clusters = .{ .first = 0, .count = 2 } }};
    try std.testing.expectError(error.MeshClustersOutOfRange, layout.validate());
    layout.submeshes = &.{.{ .levels = &.{.{ .first_index = 0, .index_count = 6 }}, .material = 0, .bounds = unit_bounds, .clusters = .{ .first = 0, .count = 1 } }};

    // The quad's four vertices, the first four indices, and its two triangles over them.
    const good: Cluster = .{ .bounds = .{ 0, 0, 0, 1 }, .sphere = .{ 0, 0, 0, 1 }, .parent_sphere = .{ 0, 0, 0, 1 }, .deviation = 0, .parent_deviation = std.math.floatMax(f32), .first_index = 0, .vertex_count = 4, .first_triangle = 0, .triangle_count = 2 };
    const quad: [2]ClusterTriangle = .{ .{ 0, 1, 2, 0 }, .{ 2, 3, 0, 0 } };
    var bytes: [4 * @sizeOf(Vertex) + 9 * 4 + @sizeOf(Cluster) + @sizeOf([2]ClusterTriangle)]u8 = undefined;
    const prefix = testBuffer(.{ 0, 1, 2, 3, 2, 3, 0, 1, 2 });
    @memcpy(bytes[0..prefix.len], &prefix);
    for ([_]struct { Cluster, [2]ClusterTriangle, ?BufferError }{
        .{ good, quad, null },
        .{ cluster: {
            var past = good;
            past.first_index = 6;
            break :cluster past;
        }, quad, error.MeshClusterInvalid },
        .{ cluster: {
            var past = good;
            past.first_triangle = 1;
            break :cluster past;
        }, quad, error.MeshClusterInvalid },
        .{ good, .{ .{ 0, 1, 2, 0 }, .{ 2, 4, 0, 0 } }, error.MeshClusterInvalid },
        .{ good, .{ .{ 0, 1, 2, 0 }, .{ 2, 3, 0, 1 } }, error.MeshClusterInvalid },
        .{ cluster: {
            var empty = good;
            empty.triangle_count = 0;
            break :cluster empty;
        }, quad, error.MeshClusterInvalid },
        .{ cluster: {
            var empty = good;
            empty.vertex_count = 0;
            break :cluster empty;
        }, quad, error.MeshClusterInvalid },
        .{ cluster: {
            var large = good;
            large.triangle_count = cluster_max_triangles + 1;
            break :cluster large;
        }, quad, error.MeshClusterInvalid },
        .{ cluster: {
            var large = good;
            large.vertex_count = cluster_max_vertices + 1;
            break :cluster large;
        }, quad, error.MeshClusterInvalid },
        .{ cluster: {
            var straying = good;
            straying.deviation = 2;
            straying.parent_deviation = 1;
            break :cluster straying;
        }, quad, error.MeshClusterInvalid },
        .{ cluster: {
            var nan = good;
            nan.sphere[3] = std.math.nan(f32);
            break :cluster nan;
        }, quad, error.MeshClusterInvalid },
    }) |case| {
        @memcpy(bytes[prefix.len..][0..@sizeOf(Cluster)], std.mem.asBytes(&case[0]));
        @memcpy(bytes[prefix.len + @sizeOf(Cluster) ..], std.mem.sliceAsBytes(&case[1]));
        if (case[2]) |expected| try std.testing.expectError(expected, layout.validateBuffer(&bytes)) else try layout.validateBuffer(&bytes);
    }
    try std.testing.expectError(error.MeshBufferSizeMismatch, layout.validateBuffer(&prefix));
}

test "any layout edited at random is parsed and checked, or refused by name, never more" {
    // The corpus's empty input is the test layout unedited. A layout `parse` accepts must have passed
    // `validate`: a submesh past the indices or a material past the list reaching the loader is a read
    // out of bounds there.
    try std.testing.fuzz({}, parseEditedLayout, .{ .corpus = &.{""} });
}

fn parseEditedLayout(_: void, smith: *std.testing.Smith) anyerror!void {
    var written: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer written.deinit();
    try testLayout().write(&written.writer);
    const bytes = written.written();
    for (0..smith.valueRangeAtMost(u8, 0, 8)) |_| {
        const at = smith.index(bytes.len);
        const len = @min(smith.valueRangeAtMost(u8, 1, 4), bytes.len - at);
        smith.bytes(bytes[at..][0..len]);
    }
    const edited = bytes[0 .. bytes.len - smith.valueRangeAtMost(u32, 0, @intCast(bytes.len))];
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const layout = parse(arena.allocator(), edited) catch return;
    for (layout.submeshes) |submesh| {
        try std.testing.expect(submesh.levels.len > 0);
        for (submesh.levels) |level| try std.testing.expect(level.first_index + level.index_count <= layout.index_count);
        try std.testing.expect(submesh.material < layout.materials.len);
    }
}

test "any buffer accepted names a vertex with every index" {
    try std.testing.fuzz({}, validateEditedBuffer, .{ .corpus = &.{""} });
}

fn validateEditedBuffer(_: void, smith: *std.testing.Smith) anyerror!void {
    var indices: [9]u32 = .{ 0, 1, 2, 2, 3, 0, 0, 1, 2 };
    for (&indices) |*index| if (smith.value(bool)) {
        index.* = smith.value(u32);
    };
    const bytes = testBuffer(indices);
    const cut: usize = smith.valueRangeAtMost(u32, 0, 8);
    testLayout().validateBuffer(bytes[0 .. bytes.len - cut]) catch return;
    try std.testing.expectEqual(@as(usize, 0), cut);
    for (indices) |index| try std.testing.expect(index < 4);
}

//! A glTF 2.0 model baked into an `asset.MeshLayout`: its default scene's meshes, each node's placement
//! in their vertices, in egg-9's space (`convert.zig`), its materials, and the images they name as pages
//! beside the layout, each to be baked (`Page`) in the color space its textures read it in.
//!
//! What it cannot show as the model means is refused by name rather than baked wrong: a primitive of
//! points or lines, a blended material, an extension the model requires, an image that is no PNG or
//! JPEG, a texture reading a second set of texture coordinates or none.

const std = @import("std");
const asset = @import("asset");

const Gltf = @import("../model/Gltf.zig");
const convert = @import("../model/convert.zig");
const meshopt = @import("meshopt.zig");
const test_model = @import("../model/test_model.zig");

const MeshLayout = asset.MeshLayout;

/// What `bake` fails with, beside what opening the model and reading its files do.
pub const BakeError = Gltf.OpenError || Gltf.ImageError || error{
    /// The model requires an extension, which the baker supports none of.
    ModelExtensionUnsupported,
    /// It has no scene to show.
    ModelHasNoScene,
    /// A primitive of points, lines, strips or fans.
    ModelPrimitiveNotTriangles,
    /// A material blending what is behind it, which the mesh format cannot draw.
    ModelMaterialBlended,
    /// An image that is no PNG or JPEG, or a texture with no image.
    ModelImageFormatUnsupported,
    /// A textured material on a primitive with no texture coordinates.
    ModelTexturedWithoutTexcoords,
    /// A texture reading a set of texture coordinates past the first.
    ModelTexcoordSetUnsupported,
    /// A factor, a vertex's value or a placed position that is no finite number, or positions spanning
    /// more than a float holds.
    ModelValuesInvalid,
    /// More vertices or indices than a `u32` counts.
    ModelTooLarge,
    /// Its scene draws no triangle.
    ModelHasNoTriangles,
};

pub const Baked = struct {
    layout: MeshLayout,
    /// The layout's buffer file.
    buffer: []const u8,
    /// Each page the layout names, once.
    pages: []const Page,
};

/// A page the layout names, still to be baked into a texture (`texture/texture.zig`): the model's image
/// as it holds it, PNG or JPEG, and how its textures read it.
pub const Page = struct {
    name: []const u8,
    image: []const u8,
    color_space: asset.texture.ColorSpace,
    mipmaps: bool,
};

/// Bakes `source`, a `.gltf` or `.glb` file, reading what it names beside it through `files`, its
/// buffer and pages named after `name`: `<name>.bin`, `<name>_<n>.texture`, each submesh with
/// up to `metadata.max_simplified_levels` simpler levels of detail. Everything returned is in `arena`,
/// the same bytes for the same model on every bake.
pub fn bake(arena: std.mem.Allocator, source: []const u8, files: Gltf.Files, name: []const u8, metadata: asset.mesh.MetaData) BakeError!Baked {
    const model = try Gltf.open(source, files);
    defer model.close();
    if (model.countRequiredExtensions() > 0) return error.ModelExtensionUnsupported;
    const scene = model.findScene() orelse return error.ModelHasNoScene;

    var baking: Baking = .{ .arena = arena, .model = model, .files = files, .name = name };
    for (try model.listScenePrimitives(arena, scene)) |placed| try baking.addPrimitive(placed.mesh, placed.index, placed.world);
    if (baking.submeshes.items.len == 0) return error.ModelHasNoTriangles;

    var bounds = baking.submeshes.items[0].bounds;
    for (baking.submeshes.items[1..]) |submesh| bounds = merge(bounds, submesh.bounds);
    try orderTriangles(arena, baking.mesh.vertices.items, baking.mesh.indices.items, baking.submeshes.items);
    for (baking.submeshes.items) |*submesh| try addLevels(arena, baking.mesh.vertices.items, &baking.mesh.indices, submesh, metadata.max_simplified_levels);
    var clusters: std.ArrayList(MeshLayout.Cluster) = .empty;
    var cluster_triangles: std.ArrayList(MeshLayout.ClusterTriangle) = .empty;
    if (metadata.clusters) for (baking.submeshes.items) |*submesh| try addClusters(arena, baking.mesh.vertices.items, &baking.mesh.indices, submesh, &clusters, &cluster_triangles);
    const indices = baking.mesh.indices.items;
    const vertices = try orderVertices(arena, baking.mesh.vertices.items, indices);
    const buffer = try arena.alloc(u8, vertices.len * @sizeOf(MeshLayout.Vertex) + indices.len * @sizeOf(u32) + clusters.items.len * @sizeOf(MeshLayout.Cluster) + cluster_triangles.items.len * @sizeOf(MeshLayout.ClusterTriangle));
    var writer: std.Io.Writer = .fixed(buffer);
    for (vertices) |*vertex| {
        for (@as(*const [12]u32, @ptrCast(vertex))) |bits| writer.writeInt(u32, bits, .little) catch unreachable;
    }
    for (indices) |index| writer.writeInt(u32, index, .little) catch unreachable;
    for (clusters.items) |*cluster| {
        for (@as(*const [20]u32, @ptrCast(cluster))) |bits| writer.writeInt(u32, bits, .little) catch unreachable;
    }
    writer.writeAll(std.mem.sliceAsBytes(cluster_triangles.items)) catch unreachable;

    return .{
        .layout = .{
            .buffer = try std.fmt.allocPrint(arena, "{s}.bin", .{name}),
            .vertex_count = @intCast(vertices.len),
            .index_count = @intCast(indices.len),
            .cluster_count = @intCast(clusters.items.len),
            .cluster_triangle_count = @intCast(cluster_triangles.items.len),
            .bounds = bounds,
            .submeshes = baking.submeshes.items,
            .materials = baking.materials.items,
            .textures = baking.textures.items,
        },
        .buffer = buffer,
        .pages = baking.pages.items,
    };
}

/// A bake in progress: the mesh so far, and the materials, textures and pages its primitives named, each
/// in the order first named.
const Baking = struct {
    arena: std.mem.Allocator,
    model: Gltf,
    files: Gltf.Files,
    name: []const u8,
    mesh: convert.Mesh = .{},
    submeshes: std.ArrayList(MeshLayout.Submesh) = .empty,
    materials: std.ArrayList(MeshLayout.Material) = .empty,
    textures: std.ArrayList(MeshLayout.Texture) = .empty,
    pages: std.ArrayList(Page) = .empty,
    /// glTF's material, or `null` for its default, to the layout's.
    material_indices: std.AutoHashMapUnmanaged(?usize, u32) = .empty,
    /// glTF's texture and the color space a role reads it in, to the layout's.
    texture_indices: std.AutoHashMapUnmanaged(struct { usize, asset.texture.ColorSpace }, u32) = .empty,
    /// glTF's image, the color space its textures read it in and whether they are mipped, to its page's
    /// name.
    page_names: std.AutoHashMapUnmanaged(struct { usize, asset.texture.ColorSpace, bool }, []const u8) = .empty,

    fn addPrimitive(self: *Baking, mesh: usize, index: usize, world: [16]f32) BakeError!void {
        const arena = self.arena;
        const info = self.model.primitive(mesh, index);
        if (info.triangles == 0) return error.ModelPrimitiveNotTriangles;
        const material_index: ?usize = if (info.material < 0) null else @intCast(info.material);
        const material = try self.resolveMaterial(material_index);
        var textured = false;
        inline for (texture_slots) |slot| textured = textured or @field(self.materials.items[material], slot) != null;
        if (textured and info.has_texcoords == 0) return error.ModelTexturedWithoutTexcoords;

        // Checked before anything is read: a count past a `u32` would be read in full first.
        const index_count = if (info.indexed != 0) info.index_count else info.vertex_count;
        if (info.vertex_count > std.math.maxInt(u32) - self.mesh.vertices.items.len or
            index_count > std.math.maxInt(u32) - self.mesh.indices.items.len) return error.ModelTooLarge;
        if (index_count % 3 != 0) return error.ModelInvalid;
        if (index_count == 0) return;

        const vertex_count = info.vertex_count;
        var primitive: convert.Primitive = .{
            .positions = try self.model.readAttribute(arena, mesh, index, .position, vertex_count),
            .normals = if (info.has_normals != 0) try self.model.readAttribute(arena, mesh, index, .normal, vertex_count) else null,
            .tangents = if (info.has_tangents != 0) try self.model.readAttribute(arena, mesh, index, .tangent, vertex_count) else null,
            .texcoords = if (info.has_texcoords != 0) try self.model.readAttribute(arena, mesh, index, .texcoord, vertex_count) else null,
            .indices = if (info.indexed != 0) try self.model.readIndices(arena, mesh, index, index_count) else try makeSequence(arena, index_count),
        };
        for (primitive.indices) |vertex| if (vertex >= vertex_count) return error.ModelInvalid;
        if (!isFinite([3]f32, primitive.positions) or !isFinite([3]f32, primitive.normals) or
            !isFinite([4]f32, primitive.tangents) or !isFinite([2]f32, primitive.texcoords)) return error.ModelValuesInvalid;
        for (convert.measureExtent(primitive.positions)) |extent| if (!std.math.isFinite(extent)) return error.ModelValuesInvalid;

        // With no normals a primitive is flat, a normal per triangle, and glTF says its tangents are
        // ignored.
        if (primitive.normals == null) {
            primitive = try convert.unweld(arena, primitive);
            primitive.normals = try convert.makeFlatNormals(arena, primitive.positions);
            primitive.tangents = null;
        }
        if (primitive.tangents == null and self.materials.items[material].normal_texture != null) {
            if (primitive.indices.len != primitive.positions.len) primitive = try convert.unweld(arena, primitive);
            // Corners all at one point lay no texture across a surface, and keep the placeholder.
            if (try Gltf.generateTangents(arena, primitive.positions, primitive.normals.?, primitive.texcoords.?)) |tangents| {
                // MikkTSpace's sign puts `cross(normal, tangent)` along +v, down the image; glTF's puts
                // it where the normal texture's green points, up the image.
                for (tangents) |*tangent| tangent[3] = -tangent[3];
                primitive.tangents = tangents;
            }
        }

        const first_index = self.mesh.indices.items.len;
        try self.mesh.place(arena, world, primitive);
        const added = self.mesh.indices.items[first_index..];
        if (added.len == 0) return;
        var bounds = pointBounds(self.mesh.vertices.items[added[0]].position);
        for (added[1..]) |vertex| bounds = merge(bounds, pointBounds(self.mesh.vertices.items[vertex].position));
        try self.submeshes.append(arena, .{
            .levels = try arena.dupe(MeshLayout.Level, &.{.{ .first_index = @intCast(first_index), .index_count = @intCast(added.len) }}),
            .material = material,
            .bounds = bounds,
        });
    }

    /// The layout's material for glTF's, made the first time a primitive names it.
    fn resolveMaterial(self: *Baking, index: ?usize) BakeError!u32 {
        if (self.material_indices.get(index)) |found| return found;
        const material: MeshLayout.Material = if (index) |at| try self.convertMaterial(self.model.material(at)) else .{};
        const resolved: u32 = @intCast(self.materials.items.len);
        try self.materials.append(self.arena, material);
        try self.material_indices.put(self.arena, index, resolved);
        return resolved;
    }

    fn convertMaterial(self: *Baking, from: Gltf.Material) BakeError!MeshLayout.Material {
        const factors = from.base_color ++ from.emissive ++ [_]f32{ from.metallic, from.roughness, from.alpha_cutoff, from.normal_texture.scale, from.occlusion_texture.scale };
        for (factors) |factor| if (!std.math.isFinite(factor)) return error.ModelValuesInvalid;
        return .{
            .base_color = from.base_color,
            .metallic = from.metallic,
            .roughness = from.roughness,
            .emissive = from.emissive,
            .alpha = switch (from.alpha_mode) {
                .@"opaque" => .@"opaque",
                .mask => .mask,
                .blend => return error.ModelMaterialBlended,
            },
            .alpha_cutoff = from.alpha_cutoff,
            .double_sided = from.double_sided != 0,
            .base_color_texture = try self.resolveTexture(from.base_color_texture, .srgb),
            .metallic_roughness_texture = try self.resolveTexture(from.metallic_roughness_texture, .linear),
            .normal_texture = try self.resolveTexture(from.normal_texture, .linear),
            .normal_scale = if (from.normal_texture.index() != null) from.normal_texture.scale else 1,
            .occlusion_texture = try self.resolveTexture(from.occlusion_texture, .linear),
            .occlusion_strength = if (from.occlusion_texture.index() != null) from.occlusion_texture.scale else 1,
            .emissive_texture = try self.resolveTexture(from.emissive_texture, .srgb),
        };
    }

    /// The layout's texture for glTF's read in `color_space` — color sRGB, data linear — made the first
    /// time a material names it so. One image read both ways is two textures, each of its own page.
    fn resolveTexture(self: *Baking, ref: Gltf.TextureRef, color_space: asset.texture.ColorSpace) BakeError!?u32 {
        const index = ref.index() orelse return null;
        if (ref.texcoord != 0) return error.ModelTexcoordSetUnsupported;
        if (self.texture_indices.get(.{ index, color_space })) |found| return found;
        const from = self.model.texture(index);
        if (from.image < 0) return error.ModelImageFormatUnsupported;
        // glTF's sampler values (OpenGL's): a minification filter without mipmaps names one of the two
        // plain filters.
        const nearest = 9728;
        const linear = 9729;
        const mipmaps = from.min_filter != nearest and from.min_filter != linear;
        const texture: MeshLayout.Texture = .{
            .page = try self.resolvePage(@intCast(from.image), color_space, mipmaps),
            .filter = if (from.mag_filter == nearest) .nearest else .linear,
            .wrap_u = convertWrap(from.wrap_s),
            .wrap_v = convertWrap(from.wrap_t),
        };
        const resolved: u32 = @intCast(self.textures.items.len);
        try self.textures.append(self.arena, texture);
        try self.texture_indices.put(self.arena, .{ index, color_space }, resolved);
        return resolved;
    }

    /// The page holding glTF's image as `color_space` and `mipmaps` bake it, named the first time a
    /// texture reads it so: a baked page holds its texels in one color space and its levels.
    fn resolvePage(self: *Baking, image: usize, color_space: asset.texture.ColorSpace, mipmaps: bool) BakeError![]const u8 {
        if (self.page_names.get(.{ image, color_space, mipmaps })) |found| return found;
        const bytes = try self.model.readImage(self.arena, image, self.files);
        if (!std.mem.startsWith(u8, bytes, "\x89PNG\r\n\x1a\n") and !std.mem.startsWith(u8, bytes, "\xff\xd8\xff")) return error.ModelImageFormatUnsupported;
        const name = try std.fmt.allocPrint(self.arena, "{s}_{d}{s}", .{ self.name, self.pages.items.len, asset.TextureImage.file_extension });
        try self.pages.append(self.arena, .{ .name = name, .image = bytes, .color_space = color_space, .mipmaps = mipmaps });
        try self.page_names.put(self.arena, .{ image, color_space, mipmaps }, name);
        return name;
    }
};

/// Each submesh's full surface ordered so the GPU reuses a vertex it has just transformed, then so
/// nearer triangles tend to come first (meshoptimizer's), in place.
fn orderTriangles(arena: std.mem.Allocator, vertices: []const MeshLayout.Vertex, indices: []u32, submeshes: []const MeshLayout.Submesh) std.mem.Allocator.Error!void {
    const scratch = try arena.alloc(u32, indices.len);
    for (submeshes) |submesh| {
        const run = indices[submesh.levels[0].first_index..][0..submesh.levels[0].index_count];
        const cached = scratch[0..run.len];
        meshopt.optimizeVertexCache(cached, run, vertices.len);
        // Up to 5% of the cache's hits given for overdraw: its library's suggestion.
        meshopt.optimizeOverdraw(run, cached, vertices, 1.05);
    }
}

/// The vertices ordered as `indices` first use them, the unused dropped: the vertices to write,
/// `indices` remapped to them in place.
fn orderVertices(arena: std.mem.Allocator, vertices: []const MeshLayout.Vertex, indices: []u32) std.mem.Allocator.Error![]const MeshLayout.Vertex {
    const ordered = try arena.alloc(MeshLayout.Vertex, vertices.len);
    return ordered[0..meshopt.optimizeVertexFetch(ordered, indices, vertices)];
}

/// How much each attribute a vertex carries beside its position — u, the normal, v, contiguous from
/// `u` — weighs in simplifying against moving the surface: texture coordinates as much as a unit of
/// position, normals half that, so a seam or a crease is kept a while longer.
const attribute_weights = [_]f32{ 1, 0.5, 0.5, 0.5, 1 };

/// `submesh`'s simpler levels, up to `max` of them, each simplified from its full surface to half the
/// triangles of the one before and ordered for the vertex cache, appended to `indices`. Its open edges
/// stay where they are, so a submesh meeting another at a seam never cracks from it, whatever level
/// either is drawn at. Stops at a level that keeps more than four fifths of the one before: a mesh that
/// will not simplify gains a level nothing would choose.
fn addLevels(arena: std.mem.Allocator, vertices: []const MeshLayout.Vertex, indices: *std.ArrayList(u32), submesh: *MeshLayout.Submesh, max: u8) std.mem.Allocator.Error!void {
    var levels: std.ArrayList(MeshLayout.Level) = .empty;
    try levels.append(arena, submesh.levels[0]);
    const full = submesh.levels[0];
    const simplified = try arena.alloc(u32, full.index_count);
    const cached = try arena.alloc(u32, full.index_count);
    for (0..max) |_| {
        const finer = levels.items[levels.items.len - 1];
        var deviation: f32 = 0;
        const count = meshopt.simplify(
            simplified,
            indices.items[full.first_index..][0..full.index_count],
            vertices,
            @offsetOf(MeshLayout.Vertex, "u"),
            &attribute_weights,
            finer.index_count / 6 * 3,
            std.math.floatMax(f32),
            .{ .lock_border = true, .sparse = true, .error_absolute = true },
            &deviation,
        );
        if (count == 0 or count * 5 > finer.index_count * 4) break;
        meshopt.optimizeVertexCache(cached[0..count], simplified[0..count], vertices.len);
        try levels.append(arena, .{
            .first_index = @intCast(indices.items.len),
            .index_count = @intCast(count),
            // Simplified from the full surface each time, so each strays from it; never less than the
            // finer level, which the format holds to.
            .deviation = @max(finer.deviation, deviation),
        });
        try indices.appendSlice(arena, cached[0..count]);
    }
    submesh.levels = levels.items;
}

/// A submesh of fewer triangles than this draws whole or by its levels: its clusters would be a handful,
/// and a compute pass picking among them costs more than they save.
pub const cluster_min_triangles = 8192;

/// `submesh`'s full surface, when large enough, cut into clusters and simplified group by group into
/// coarser clusters (meshoptimizer's `clusterlod`): each cluster's vertices appended to `indices` in the
/// order its triangles first use them, its triangles to `triangles` as places among those, and the
/// cluster to `clusters`, with the sphere and deviation it is drawn by and its parent's. Locked at open
/// edges and seams as levels are, so a cut of the hierarchy never cracks.
fn addClusters(arena: std.mem.Allocator, vertices: []const MeshLayout.Vertex, indices: *std.ArrayList(u32), submesh: *MeshLayout.Submesh, clusters: *std.ArrayList(MeshLayout.Cluster), triangles: *std.ArrayList(MeshLayout.ClusterTriangle)) std.mem.Allocator.Error!void {
    const full = submesh.levels[0];
    if (full.index_count / 3 < cluster_min_triangles) return;
    var config = meshopt.clod.clodDefaultConfig(MeshLayout.cluster_max_triangles);
    config.max_vertices = MeshLayout.cluster_max_vertices;
    // Each cluster's own sphere, for culling it, rather than its group's.
    config.optimize_bounds = true;
    var built: ClusterBuild = .{ .arena = arena };
    const positions: [*]const f32 = @ptrCast(&vertices[0].position);
    const attributes: [*]const f32 = @ptrCast(&vertices[0].u);
    meshopt.clod.clodBuild(config, .{
        .indices = indices.items[full.first_index..].ptr,
        .index_count = full.index_count,
        .vertex_count = vertices.len,
        .vertex_positions = positions,
        .vertex_positions_stride = @sizeOf(MeshLayout.Vertex),
        .vertex_attributes = attributes,
        .vertex_attributes_stride = @sizeOf(MeshLayout.Vertex),
        .attribute_weights = &attribute_weights,
        .attribute_count = attribute_weights.len,
        // Texture coordinates and normals that differ either side of an edge keep it: a seam or a
        // crease, simplified permissively everywhere else.
        .attribute_protect_mask = (1 << attribute_weights.len) - 1,
    }, &built, ClusterBuild.onGroup);
    if (built.failed) return error.OutOfMemory;

    const first: u32 = @intCast(clusters.items.len);
    for (built.clusters.items) |made| {
        const parent = built.groups.items[made.group].simplified;
        const own: meshopt.clod.Bounds = if (made.refined >= 0) built.groups.items[@intCast(made.refined)].simplified else .{ .center = made.bounds.center, .radius = made.bounds.radius, .@"error" = 0 };
        const first_index: u32 = @intCast(indices.items.len);
        const first_triangle: u32 = @intCast(triangles.items.len);
        try triangles.ensureUnusedCapacity(arena, made.indices.len / 3);
        var corners: [3]u8 = undefined;
        for (made.indices, 0..) |index, at| {
            const own_vertices = indices.items[first_index..];
            const place = std.mem.indexOfScalar(u32, own_vertices, index) orelse place: {
                try indices.append(arena, index);
                break :place own_vertices.len;
            };
            corners[at % 3] = @intCast(place);
            if (at % 3 == 2) triangles.appendAssumeCapacity(corners ++ [_]u8{0});
        }
        const vertex_count: u32 = @intCast(indices.items.len - first_index);
        std.debug.assert(vertex_count <= MeshLayout.cluster_max_vertices);
        try clusters.append(arena, .{
            .bounds = made.bounds.center ++ [_]f32{made.bounds.radius},
            .sphere = own.center ++ [_]f32{own.radius},
            .parent_sphere = parent.center ++ [_]f32{parent.radius},
            .deviation = own.@"error",
            .parent_deviation = parent.@"error",
            .first_index = first_index,
            .vertex_count = vertex_count,
            .first_triangle = first_triangle,
            .triangle_count = @intCast(made.indices.len / 3),
        });
    }
    submesh.clusters = .{ .first = first, .count = @intCast(clusters.items.len - first) };
}

/// What the cluster builder hands back as it goes, kept: each group and each cluster with the group it
/// is in.
const ClusterBuild = struct {
    arena: std.mem.Allocator,
    groups: std.ArrayList(meshopt.clod.Group) = .empty,
    clusters: std.ArrayList(Made) = .empty,
    /// Out of memory inside a callback, which returns no error.
    failed: bool = false,

    const Made = struct {
        group: u32,
        refined: c_int,
        bounds: meshopt.clod.Bounds,
        indices: []const u32,
    };

    fn onGroup(context: ?*anyopaque, group: meshopt.clod.Group, clusters: [*]const meshopt.clod.Cluster, count: usize) callconv(.c) c_int {
        const self: *ClusterBuild = @ptrCast(@alignCast(context.?));
        const id: u32 = @intCast(self.groups.items.len);
        self.record(id, group, clusters[0..count]) catch {
            self.failed = true;
        };
        return @intCast(id);
    }

    fn record(self: *ClusterBuild, id: u32, group: meshopt.clod.Group, clusters: []const meshopt.clod.Cluster) std.mem.Allocator.Error!void {
        try self.groups.append(self.arena, group);
        for (clusters) |cluster| try self.clusters.append(self.arena, .{
            .group = id,
            .refined = cluster.refined,
            .bounds = cluster.bounds,
            .indices = try self.arena.dupe(u32, cluster.indices[0..cluster.index_count]),
        });
    }
};

const texture_slots = .{ "base_color_texture", "metallic_roughness_texture", "normal_texture", "occlusion_texture", "emissive_texture" };

/// glTF's wrap values (OpenGL's).
fn convertWrap(wrap: c_int) MeshLayout.Wrap {
    return switch (wrap) {
        33071 => .clamp_to_edge,
        33648 => .mirrored_repeat,
        else => .repeat,
    };
}

fn isFinite(comptime T: type, values: ?[]const T) bool {
    const floats: []const f32 = @ptrCast(values orelse return true);
    for (floats) |value| if (!std.math.isFinite(value)) return false;
    return true;
}

fn makeSequence(arena: std.mem.Allocator, count: usize) std.mem.Allocator.Error![]const u32 {
    const sequence = try arena.alloc(u32, count);
    for (sequence, 0..) |*value, at| value.* = @intCast(at);
    return sequence;
}

fn pointBounds(point: [3]f32) MeshLayout.Bounds {
    return .{ .min = point, .max = point };
}

fn merge(a: MeshLayout.Bounds, b: MeshLayout.Bounds) MeshLayout.Bounds {
    var merged = a;
    for (0..3) |axis| {
        merged.min[axis] = @min(a.min[axis], b.min[axis]);
        merged.max[axis] = @max(a.max[axis], b.max[axis]);
    }
    return merged;
}

const TestModel = test_model.TestModel;
const TestFiles = test_model.TestFiles;
const test_images = test_model.test_images;

/// `model` built and baked, named `model`.
fn bakeModel(model: TestModel, arena: std.mem.Allocator) !Baked {
    return bake(arena, (try model.build(arena)).file, .none, "model", .{});
}

/// The vertices and indices a baked buffer holds, read back as the loader reads them.
fn readBuffer(arena: std.mem.Allocator, baked: Baked) !struct { vertices: []MeshLayout.Vertex, indices: []u32 } {
    try baked.layout.validate();
    try baked.layout.validateBuffer(baked.buffer);
    const vertices = try arena.alloc(MeshLayout.Vertex, baked.layout.vertex_count);
    var reader: std.Io.Reader = .fixed(baked.buffer);
    for (vertices) |*vertex| for (@as(*[12]u32, @ptrCast(vertex))) |*bits| {
        bits.* = try reader.takeInt(u32, .little);
    };
    const indices = try arena.alloc(u32, baked.layout.index_count);
    for (indices) |*index| index.* = try reader.takeInt(u32, .little);
    return .{ .vertices = vertices, .indices = indices };
}

test "a quad is baked facing -z, its uv as it was, in glTF's default material" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const baked = try bakeModel(TestModel{}, arena.allocator());
    const read = try readBuffer(arena.allocator(), baked);
    try std.testing.expectEqual(@as(usize, 4), read.vertices.len);
    try std.testing.expectEqualStrings("model.bin", baked.layout.buffer);
    try std.testing.expectEqual(MeshLayout.Material{}, baked.layout.materials[0]);
    try std.testing.expectEqual([2]f32{ 1, 1 }, [2]f32{ read.vertices[1].u, read.vertices[1].v });
    try std.testing.expectEqual(MeshLayout.Bounds{ .min = .{ 0, 0, 0 }, .max = .{ 1, 1, 0 } }, baked.layout.bounds);
    try convert.testing.expectFormatInvariants(read.vertices, read.indices, .{ 0, 1, 0 });
}

test "a normal texture with no tangents gets MikkTSpace's, green up the image, welded back to four corners" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const baked = try bakeModel(TestModel{
        .material = "{\"normalTexture\":{\"index\":0}}",
        .extra = ",\"textures\":[{\"source\":0}]" ++ test_images,
    }, arena.allocator());
    const read = try readBuffer(arena.allocator(), baked);
    try std.testing.expectEqual(@as(usize, 4), read.vertices.len);
    try convert.testing.expectFormatInvariants(read.vertices, read.indices, .{ 0, 1, 0 });
}

test "tangents in the file are kept, and their green points up the image too" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const baked = try bakeModel(TestModel{
        .tangents = &.{ .{ 1, 0, 0, 1 }, .{ 1, 0, 0, 1 }, .{ 1, 0, 0, 1 }, .{ 1, 0, 0, 1 } },
        .material = "{\"normalTexture\":{\"index\":0,\"scale\":0.5}}",
        .extra = ",\"textures\":[{\"source\":0}]" ++ test_images,
    }, arena.allocator());
    const read = try readBuffer(arena.allocator(), baked);
    try std.testing.expectEqual(@as(f32, 0.5), baked.layout.materials[0].normal_scale);
    try convert.testing.expectFormatInvariants(read.vertices, read.indices, .{ 0, 1, 0 });
}

test "a primitive with no normals is flat, a corner per triangle, and its tangents ignored" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const baked = try bakeModel(TestModel{
        .normals = null,
        // Tangents pointing nowhere useful, which glTF says are ignored without normals.
        .tangents = &.{ .{ 0, 1, 0, 1 }, .{ 0, 1, 0, 1 }, .{ 0, 1, 0, 1 }, .{ 0, 1, 0, 1 } },
        .material = "{\"normalTexture\":{\"index\":0}}",
        .extra = ",\"textures\":[{\"source\":0}]" ++ test_images,
    }, arena.allocator());
    const read = try readBuffer(arena.allocator(), baked);
    for (read.vertices) |vertex| try std.testing.expectEqual([3]f32{ 0, 0, -1 }, vertex.normal);
    try convert.testing.expectFormatInvariants(read.vertices, read.indices, .{ 0, 1, 0 });
}

test "a hierarchy is flattened depth first, each node placed by its parents, a mirrored one turned round" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const baked = try bakeModel(TestModel{
        .nodes = "[{\"children\":[1],\"translation\":[10,0,0]},{\"mesh\":0,\"translation\":[0,5,0]},{\"mesh\":0,\"scale\":[-1,1,1]}]",
        .scene = "{\"nodes\":[0,2]}",
    }, arena.allocator());
    const read = try readBuffer(arena.allocator(), baked);
    try std.testing.expectEqual(@as(usize, 2), baked.layout.submeshes.len);
    // The child under its parent: the quad moved by (10, 5, 0).
    try std.testing.expectEqual(MeshLayout.Bounds{ .min = .{ 10, 5, 0 }, .max = .{ 11, 6, 0 } }, baked.layout.submeshes[0].bounds);
    // The mirrored root: x from -1 to 0.
    try std.testing.expectEqual(MeshLayout.Bounds{ .min = .{ -1, 0, 0 }, .max = .{ 0, 1, 0 } }, baked.layout.submeshes[1].bounds);
    try std.testing.expectEqual(MeshLayout.Bounds{ .min = .{ -1, 0, 0 }, .max = .{ 11, 6, 0 } }, baked.layout.bounds);
    try convert.testing.expectFormatInvariants(read.vertices, read.indices, .{ 0, 1, 0 });
}

test "each texture is read in its role's color space, one image read both ways two textures of two pages" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const baked = try bakeModel(TestModel{
        .material =
        \\{"pbrMetallicRoughness":{"baseColorTexture":{"index":0}},"normalTexture":{"index":0},
        \\ "occlusionTexture":{"index":0,"strength":0.25},"emissiveTexture":{"index":1},"alphaMode":"MASK","doubleSided":true}
        ,
        .extra = ",\"textures\":[{\"source\":0},{\"source\":1,\"sampler\":0}]" ++
            ",\"samplers\":[{\"magFilter\":9728,\"minFilter\":9729,\"wrapS\":33071,\"wrapT\":33648}]" ++ test_images,
    }, arena.allocator());
    const textures = baked.layout.textures;
    try std.testing.expectEqual(@as(usize, 3), textures.len);
    try std.testing.expectEqualStrings("model_0.texture", textures[0].page);
    try std.testing.expectEqualStrings("model_1.texture", textures[1].page);
    try std.testing.expectEqual(MeshLayout.Texture{ .page = textures[2].page, .filter = .nearest, .wrap_u = .clamp_to_edge, .wrap_v = .mirrored_repeat }, textures[2]);
    try std.testing.expectEqualStrings("model_2.texture", textures[2].page);
    const material = baked.layout.materials[0];
    try std.testing.expectEqual(@as(?u32, 0), material.base_color_texture);
    try std.testing.expectEqual(@as(?u32, 1), material.normal_texture);
    try std.testing.expectEqual(@as(?u32, 1), material.occlusion_texture);
    try std.testing.expectEqual(@as(?u32, 2), material.emissive_texture);
    try std.testing.expectEqual(@as(f32, 0.25), material.occlusion_strength);
    try std.testing.expectEqual(MeshLayout.Alpha.mask, material.alpha);
    try std.testing.expect(material.double_sided);
    // The first image as color and as data, each a page baked its own way; the second as color, unmipped
    // since its sampler's minification filter is a plain one.
    const pages = baked.pages;
    try std.testing.expectEqual(@as(usize, 3), pages.len);
    for (pages, [_][]const u8{ "\x89PNG\r\n\x1a\npng", "\x89PNG\r\n\x1a\npng", "\xff\xd8\xffjpg" }) |page, image| try std.testing.expectEqualStrings(image, page.image);
    try std.testing.expectEqual(asset.texture.ColorSpace.srgb, pages[0].color_space);
    try std.testing.expectEqual(asset.texture.ColorSpace.linear, pages[1].color_space);
    try std.testing.expectEqual(asset.texture.ColorSpace.srgb, pages[2].color_space);
    try std.testing.expect(pages[0].mipmaps and pages[1].mipmaps and !pages[2].mipmaps);
}

test "a buffer and an image beside the model are read through its files, their names decoded" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const model: TestModel = .{
        .buffer_file = "quad%20data.bin",
        .material = "{\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0}}}",
        .extra = ",\"textures\":[{\"source\":0}],\"images\":[{\"uri\":\"color%20map.png\"}]",
    };
    const built = try model.build(arena.allocator());
    const files: TestFiles = .{ .names = &.{ "quad data.bin", "color map.png" }, .contents = &.{ built.buffer, "\x89PNG\r\n\x1a\nfile" } };
    const baked = try bake(arena.allocator(), built.file, files.files(), "model", .{});
    try std.testing.expectEqualStrings("\x89PNG\r\n\x1a\nfile", baked.pages[0].image);
    _ = try readBuffer(arena.allocator(), baked);
    // With no files, or a name reaching out of the model's directory, it is refused.
    try std.testing.expectError(error.ModelFileUnreadable, bake(arena.allocator(), built.file, .none, "model", .{}));
    const escaping = try (TestModel{ .buffer_file = "../quad.bin" }).build(arena.allocator());
    try std.testing.expectError(error.ModelFileNotBeside, bake(arena.allocator(), escaping.file, files.files(), "model", .{}));
}

test "corners all at one point under a normal texture keep the placeholder tangent, where MikkTSpace has no extent to divide by" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const baked = try bakeModel(TestModel{
        .positions = &.{ .{ 2, 3, 4 }, .{ 2, 3, 4 }, .{ 2, 3, 4 }, .{ 2, 3, 4 } },
        .material = "{\"normalTexture\":{\"index\":0}}",
        .extra = ",\"textures\":[{\"source\":0}]" ++ test_images,
    }, arena.allocator());
    const read = try readBuffer(arena.allocator(), baked);
    // +x and +1 in glTF's space, relabeled: +x and -1.
    for (read.vertices) |vertex| try std.testing.expectEqual([4]f32{ 1, 0, 0, -1 }, vertex.tangent);
}

test "a normal-mapped cube with no tangents gets MikkTSpace's, whatever its sort's seed does" {
    // MikkTSpace rotates its quicksort's seed by `seed >> (32 - t)`, a shift by 32 when t is 0 — undefined
    // in C, a trap under the sanitizer — which a cube's corners reach where a quad's do not. The build
    // compiles it with the shift masked (`build/internal/modules.zig`).
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var positions: [24][3]f32 = undefined;
    var normals: [24][3]f32 = undefined;
    var texcoords: [24][2]f32 = undefined;
    var indices: [36]u32 = undefined;
    var face: usize = 0;
    for (0..3) |axis| for ([_]f32{ 1, -1 }) |sign| {
        var n: [3]f32 = .{ 0, 0, 0 };
        n[axis] = sign;
        var u: [3]f32 = .{ 0, 0, 0 };
        u[(axis + 1) % 3] = 1;
        var v: [3]f32 = .{ 0, 0, 0 };
        v[(axis + 2) % 3] = 1;
        const corners = [_][2]f32{ .{ -1, -1 }, .{ 1, -1 }, .{ 1, 1 }, .{ -1, 1 } };
        for (corners, 0..) |corner, at| {
            for (0..3) |i| positions[face * 4 + at][i] = 0.5 * n[i] + 0.5 * corner[0] * u[i] + 0.5 * corner[1] * v[i];
            normals[face * 4 + at] = n;
            texcoords[face * 4 + at] = .{ (corner[0] + 1) / 2, (1 - corner[1]) / 2 };
        }
        // Counterclockwise from outside: u, v, n is right-handed for a + face, so a − face turns back.
        const order: [6]u32 = if (sign > 0) .{ 0, 1, 2, 2, 3, 0 } else .{ 0, 2, 1, 2, 0, 3 };
        for (order, 0..) |corner, at| indices[face * 6 + at] = @intCast(face * 4 + corner);
        face += 1;
    };
    const baked = try bakeModel(TestModel{
        .positions = &positions,
        .normals = &normals,
        .texcoords = &texcoords,
        .indices = &indices,
        .material = "{\"normalTexture\":{\"index\":0}}",
        .extra = ",\"textures\":[{\"source\":0}]" ++ test_images,
    }, arena.allocator());
    _ = try readBuffer(arena.allocator(), baked);
}

// A run of a submesh reordered at the wrong place scrambles its triangles, and a vertex left where it was
// while its indices are remapped draws another; either shows here as a triangle the model lacks.
test "a mesh is ordered for the GPU: every triangle kept, the vertices as the indices first use them, an unused one dropped" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    // An 8×8 grid of quads facing +z, its triangles listed last first, and a vertex nothing uses.
    const side = 8;
    var positions: [(side + 1) * (side + 1) + 1][3]f32 = undefined;
    const normals: [positions.len][3]f32 = @splat(.{ 0, 0, 1 });
    var texcoords: [positions.len][2]f32 = undefined;
    for (0..side + 1) |y| for (0..side + 1) |x| {
        positions[y * (side + 1) + x] = .{ @floatFromInt(x), @floatFromInt(y), 0 };
        texcoords[y * (side + 1) + x] = .{ @floatFromInt(x), @floatFromInt(y) };
    };
    positions[positions.len - 1] = .{ 100, 100, 0 };
    texcoords[positions.len - 1] = .{ 0, 0 };
    var indices: [side * side * 6]u32 = undefined;
    for (0..side) |y| for (0..side) |x| {
        const corner: u32 = @intCast(y * (side + 1) + x);
        const quad = [6]u32{ corner, corner + 1, corner + side + 2, corner + side + 2, corner + side + 1, corner };
        const at = indices.len - (y * side + x + 1) * 6;
        indices[at..][0..6].* = quad;
    };
    // The full surface alone: its levels are triangles of their own.
    const model = try (TestModel{ .positions = &positions, .normals = &normals, .texcoords = &texcoords, .indices = &indices }).build(arena.allocator());
    const baked = try bake(arena.allocator(), model.file, .none, "model", .{ .max_simplified_levels = 0 });
    const read = try readBuffer(arena.allocator(), baked);
    try std.testing.expectEqual((side + 1) * (side + 1), read.vertices.len);
    var next: u32 = 0;
    for (read.indices) |index| {
        try std.testing.expect(index <= next);
        if (index == next) next += 1;
    }

    const Triangle = [3][3]f32;
    const lessThan = struct {
        fn corner(_: void, a: [3]f32, b: [3]f32) bool {
            return std.mem.lessThan(f32, &a, &b);
        }
        fn triangle(_: void, a: Triangle, b: Triangle) bool {
            return std.mem.lessThan(f32, @as(*const [9]f32, @ptrCast(&a)), @as(*const [9]f32, @ptrCast(&b)));
        }
    };
    const sortTriangles = struct {
        fn of(arena_allocator: std.mem.Allocator, points: []const [3]f32, list: []const u32) ![]Triangle {
            const triangles = try arena_allocator.alloc(Triangle, list.len / 3);
            for (triangles, 0..) |*triangle, at| {
                for (triangle, list[at * 3 ..][0..3]) |*corner, index| corner.* = points[index];
                std.mem.sort([3]f32, triangle, {}, lessThan.corner);
            }
            std.mem.sort(Triangle, triangles, {}, lessThan.triangle);
            return triangles;
        }
    };
    const baked_points = try arena.allocator().alloc([3]f32, read.vertices.len);
    // egg-9's space mirrors glTF's z, which is 0 throughout.
    for (baked_points, read.vertices) |*point, vertex| point.* = .{ vertex.position[0], vertex.position[1], -vertex.position[2] };
    try std.testing.expectEqualSlices(Triangle, try sortTriangles.of(arena.allocator(), &positions, &indices), try sortTriangles.of(arena.allocator(), baked_points, read.indices));
    try convert.testing.expectFormatInvariants(read.vertices, read.indices, .{ 0, 1, 0 });
}

/// A grid of `side` by `side` quads over x and y, its height a ripple, facing -z in glTF's space: what
/// simplifying has something to take away from.
fn rippledGrid(comptime side: usize) struct { positions: [(side + 1) * (side + 1)][3]f32, normals: [(side + 1) * (side + 1)][3]f32, texcoords: [(side + 1) * (side + 1)][2]f32, indices: [side * side * 6]u32 } {
    var made: struct { positions: [(side + 1) * (side + 1)][3]f32, normals: [(side + 1) * (side + 1)][3]f32, texcoords: [(side + 1) * (side + 1)][2]f32, indices: [side * side * 6]u32 } = undefined;
    for (0..side + 1) |y| for (0..side + 1) |x| {
        const fx: f32 = @floatFromInt(x);
        const fy: f32 = @floatFromInt(y);
        made.positions[y * (side + 1) + x] = .{ fx, fy, 0.3 * @sin(fx * 0.7) * @cos(fy * 0.5) };
        made.normals[y * (side + 1) + x] = .{ 0, 0, 1 };
        made.texcoords[y * (side + 1) + x] = .{ fx / @as(f32, side), fy / @as(f32, side) };
    };
    for (0..side) |y| for (0..side) |x| {
        const corner: u32 = @intCast(y * (side + 1) + x);
        const row: u32 = side + 1;
        made.indices[(y * side + x) * 6 ..][0..6].* = .{ corner, corner + 1, corner + row + 1, corner + row + 1, corner + row, corner };
    };
    return .{ .positions = made.positions, .normals = made.normals, .texcoords = made.texcoords, .indices = made.indices };
}

// Levels a renderer chooses between by their deviation on screen: one with as many triangles as the
// last, or straying less from the full surface than a finer one, would be chosen wrongly or never.
test "a submesh gets simpler levels, each with fewer triangles and straying no less, every triangle facing its normal" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const grid = rippledGrid(24);
    const baked = try bakeModel(TestModel{ .positions = &grid.positions, .normals = &grid.normals, .texcoords = &grid.texcoords, .indices = &grid.indices }, arena.allocator());
    const read = try readBuffer(arena.allocator(), baked);
    const levels = baked.layout.submeshes[0].levels;
    try std.testing.expect(levels.len >= 3);
    try std.testing.expectEqual(@as(u32, grid.indices.len), levels[0].index_count);
    for (levels[1..], levels[0 .. levels.len - 1]) |level, finer| {
        try std.testing.expect(level.index_count < finer.index_count);
        try std.testing.expect(level.deviation >= finer.deviation);
    }
    try std.testing.expect(levels[levels.len - 1].deviation > 0);
    try convert.testing.expectFormatInvariants(read.vertices, read.indices, .{ 0, 1, 0 });
}

// A submesh meeting another at a seam cracks from it where a simpler level moves the seam: every
// vertex on the grid's edge is in every level.
test "a submesh's open edge is kept by every level" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const side = 24;
    const grid = rippledGrid(side);
    const baked = try bakeModel(TestModel{ .positions = &grid.positions, .normals = &grid.normals, .texcoords = &grid.texcoords, .indices = &grid.indices }, arena.allocator());
    const read = try readBuffer(arena.allocator(), baked);
    const levels = baked.layout.submeshes[0].levels;
    try std.testing.expect(levels.len >= 2);
    for (levels) |level| {
        const used = read.indices[level.first_index..][0..level.index_count];
        for (grid.positions) |position| {
            const on_edge = position[0] == 0 or position[0] == side or position[1] == 0 or position[1] == side;
            if (!on_edge) continue;
            var found = false;
            for (used) |index| {
                const at = read.vertices[index].position;
                // egg-9's space mirrors glTF's z.
                if (at[0] == position[0] and at[1] == position[1] and at[2] == -position[2]) found = true;
            }
            try std.testing.expect(found);
        }
    }
}

test "a mesh asked for no simpler levels has its full surface alone" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const grid = rippledGrid(24);
    const model = try (TestModel{ .positions = &grid.positions, .normals = &grid.normals, .texcoords = &grid.texcoords, .indices = &grid.indices }).build(arena.allocator());
    const baked = try bake(arena.allocator(), model.file, .none, "model", .{ .max_simplified_levels = 0 });
    try std.testing.expectEqual(1, baked.layout.submeshes[0].levels.len);
    const two = try bake(arena.allocator(), model.file, .none, "model", .{ .max_simplified_levels = 2 });
    try std.testing.expectEqual(3, two.layout.submeshes[0].levels.len);
}

/// A closed sphere: an octahedron's faces each split in four `levels` times, every vertex shared by the
/// triangles round it, wound counterclockwise seen from outside.
fn subdividedSphere(arena: std.mem.Allocator, levels: usize) !struct { positions: []const [3]f32, normals: []const [3]f32, texcoords: []const [2]f32, indices: []const u32 } {
    var positions: std.ArrayList([3]f32) = .empty;
    try positions.appendSlice(arena, &.{ .{ 1, 0, 0 }, .{ -1, 0, 0 }, .{ 0, 1, 0 }, .{ 0, -1, 0 }, .{ 0, 0, 1 }, .{ 0, 0, -1 } });
    var triangles: std.ArrayList([3]u32) = .empty;
    try triangles.appendSlice(arena, &.{ .{ 0, 2, 4 }, .{ 2, 1, 4 }, .{ 1, 3, 4 }, .{ 3, 0, 4 }, .{ 2, 0, 5 }, .{ 1, 2, 5 }, .{ 3, 1, 5 }, .{ 0, 3, 5 } });
    for (0..levels) |_| {
        var middles: std.AutoHashMapUnmanaged([2]u32, u32) = .empty;
        var next: std.ArrayList([3]u32) = .empty;
        for (triangles.items) |triangle| {
            var mid: [3]u32 = undefined;
            for (&mid, 0..) |*m, side| {
                const a = triangle[side];
                const b = triangle[(side + 1) % 3];
                const key: [2]u32 = .{ @min(a, b), @max(a, b) };
                const found = try middles.getOrPut(arena, key);
                if (!found.found_existing) {
                    const pa: @Vector(3, f32) = positions.items[a];
                    const pb: @Vector(3, f32) = positions.items[b];
                    const sum = pa + pb;
                    const point = sum / @as(@Vector(3, f32), @splat(@sqrt(@reduce(.Add, sum * sum))));
                    found.value_ptr.* = @intCast(positions.items.len);
                    try positions.append(arena, point);
                }
                m.* = found.value_ptr.*;
            }
            try next.appendSlice(arena, &.{ .{ triangle[0], mid[0], mid[2] }, .{ mid[0], triangle[1], mid[1] }, .{ mid[2], mid[1], triangle[2] }, .{ mid[0], mid[1], mid[2] } });
        }
        triangles = next;
    }
    const texcoords = try arena.alloc([2]f32, positions.items.len);
    @memset(texcoords, .{ 0, 0 });
    return .{ .positions = positions.items, .normals = positions.items, .texcoords = texcoords, .indices = std.mem.bytesAsSlice(u32, std.mem.sliceAsBytes(triangles.items)) };
}

/// The clusters a baked mesh's buffer holds, and their triangles.
fn readClusters(arena: std.mem.Allocator, baked: Baked) !struct { clusters: []MeshLayout.Cluster, triangles: []MeshLayout.ClusterTriangle } {
    const clusters = try arena.alloc(MeshLayout.Cluster, baked.layout.cluster_count);
    const start = baked.layout.vertex_count * @sizeOf(MeshLayout.Vertex) + baked.layout.index_count * 4;
    @memcpy(std.mem.sliceAsBytes(clusters), baked.buffer[start..][0 .. clusters.len * @sizeOf(MeshLayout.Cluster)]);
    const triangles = try arena.alloc(MeshLayout.ClusterTriangle, baked.layout.cluster_triangle_count);
    @memcpy(std.mem.sliceAsBytes(triangles), baked.buffer[start + clusters.len * @sizeOf(MeshLayout.Cluster) ..]);
    return .{ .clusters = clusters, .triangles = triangles };
}

// A renderer draws each cluster whose own deviation is within what it allows and its parent's past it.
// Where two clusters of different depths meet, a crack opens unless their shared edge is the same on
// both: so wherever the cut falls, every edge of what is drawn is shared by exactly two triangles, as
// the closed sphere's are. A cluster listing a vertex twice transforms it twice, which no picture shows.
test "a large submesh's clusters cover a closed surface with no crack at any cut through them, each listing the vertices its triangles use once" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const sphere = try subdividedSphere(arena.allocator(), 6);
    const baked = try bakeModel(TestModel{ .positions = sphere.positions, .normals = sphere.normals, .texcoords = sphere.texcoords, .indices = sphere.indices }, arena.allocator());
    const read = try readBuffer(arena.allocator(), baked);
    const read_clusters = try readClusters(arena.allocator(), baked);
    const clusters = read_clusters.clusters;
    const run = baked.layout.submeshes[0].clusters.?;
    try std.testing.expect(run.count > 64);
    var max_deviation: f32 = 0;
    for (clusters) |cluster| {
        try std.testing.expect(cluster.triangle_count <= MeshLayout.cluster_max_triangles);
        try std.testing.expect(cluster.deviation <= cluster.parent_deviation);
        if (cluster.parent_deviation < std.math.floatMax(f32)) max_deviation = @max(max_deviation, cluster.parent_deviation);
        const own = read.indices[cluster.first_index..][0..cluster.vertex_count];
        var used: [MeshLayout.cluster_max_vertices]bool = @splat(false);
        for (read_clusters.triangles[cluster.first_triangle..][0..cluster.triangle_count]) |triangle| {
            for (triangle[0..3]) |corner| used[corner] = true;
        }
        for (own, 0..) |vertex, at| {
            try std.testing.expect(used[at]);
            try std.testing.expectEqual(at, std.mem.indexOfScalar(u32, own, vertex).?);
        }
    }
    try std.testing.expect(max_deviation > 0);

    // Vertices told apart by position, as an edge is shared.
    var welded: std.AutoHashMapUnmanaged([3]u32, u32) = .empty;
    const ids = try arena.allocator().alloc(u32, read.vertices.len);
    for (read.vertices, ids) |vertex, *id| {
        const found = try welded.getOrPut(arena.allocator(), @bitCast(vertex.position));
        if (!found.found_existing) found.value_ptr.* = welded.count() - 1;
        id.* = found.value_ptr.*;
    }
    // A cut at each cluster's own deviation draws it, its parent straying more: every cluster is drawn
    // by some cut, the finest cut, at 0, draws the full surface, and one past every parent's draws the
    // roots alone, however far away.
    var thresholds: std.ArrayList(f32) = .empty;
    for (clusters) |cluster| try thresholds.append(arena.allocator(), cluster.deviation);
    try thresholds.append(arena.allocator(), max_deviation);
    std.mem.sort(f32, thresholds.items, {}, std.sort.asc(f32));
    var drawn_before: usize = std.math.maxInt(usize);
    var cuts: usize = 0;
    for (thresholds.items, 0..) |threshold, at_threshold| {
        if (at_threshold > 0 and thresholds.items[at_threshold - 1] == threshold) continue;
        var edges: std.AutoHashMapUnmanaged([2]u32, u32) = .empty;
        var drawn: usize = 0;
        for (clusters) |cluster| {
            if (!(cluster.deviation <= threshold and cluster.parent_deviation > threshold)) continue;
            const own = read.indices[cluster.first_index..][0..cluster.vertex_count];
            for (read_clusters.triangles[cluster.first_triangle..][0..cluster.triangle_count]) |triangle| {
                drawn += 1;
                for (0..3) |side| {
                    const a = ids[own[triangle[side]]];
                    const b = ids[own[triangle[(side + 1) % 3]]];
                    const found = try edges.getOrPut(arena.allocator(), .{ @min(a, b), @max(a, b) });
                    if (!found.found_existing) found.value_ptr.* = 0;
                    found.value_ptr.* += 1;
                }
            }
        }
        if (cuts == 0) try std.testing.expectEqual(sphere.indices.len / 3, drawn);
        try std.testing.expect(drawn > 0);
        var it = edges.valueIterator();
        while (it.next()) |shared| try std.testing.expectEqual(@as(u32, 2), shared.*);
        // Coarser cuts draw no more.
        try std.testing.expect(drawn <= drawn_before);
        drawn_before = drawn;
        cuts += 1;
    }
    try std.testing.expect(cuts >= 4);
}

test "a submesh too small, or a mesh asked for none, has no clusters" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const grid = rippledGrid(24);
    const small = try bakeModel(TestModel{ .positions = &grid.positions, .normals = &grid.normals, .texcoords = &grid.texcoords, .indices = &grid.indices }, arena.allocator());
    try std.testing.expectEqual(null, small.layout.submeshes[0].clusters);
    try std.testing.expectEqual(0, small.layout.cluster_count);
    const sphere = try subdividedSphere(arena.allocator(), 6);
    const model = try (TestModel{ .positions = sphere.positions, .normals = sphere.normals, .texcoords = sphere.texcoords, .indices = sphere.indices }).build(arena.allocator());
    const none = try bake(arena.allocator(), model.file, .none, "model", .{ .clusters = false });
    try std.testing.expectEqual(null, none.layout.submeshes[0].clusters);
}

test "a glb's own buffer is read as an embedded one is, wherever its bytes sit in memory" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const built = try (TestModel{ .glb = true }).build(arena.allocator());
    // One byte off any alignment the allocator gave: cgltf reads the chunk's values in place.
    const shifted = try arena.allocator().alloc(u8, built.file.len + 1);
    @memcpy(shifted[1..], built.file);
    const baked = try bake(arena.allocator(), shifted[1..], .none, "model", .{});
    const read = try readBuffer(arena.allocator(), baked);
    try std.testing.expectEqual(@as(usize, 4), read.vertices.len);
    try convert.testing.expectFormatInvariants(read.vertices, read.indices, .{ 0, 1, 0 });
}

test "the same model bakes to the same bytes" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const model: TestModel = .{
        .normals = null,
        .material = "{\"normalTexture\":{\"index\":0}}",
        .extra = ",\"textures\":[{\"source\":0}]" ++ test_images,
        .nodes = "[{\"mesh\":0,\"rotation\":[0,0.38268343,0,0.9238795]},{\"mesh\":0,\"scale\":[1,-2,1]}]",
        .scene = "{\"nodes\":[0,1]}",
    };
    var written: [2][]const u8 = undefined;
    var buffers: [2][]const u8 = undefined;
    for (&written, &buffers) |*layout, *buffer| {
        const baked = try bakeModel(model, arena.allocator());
        var out: std.Io.Writer.Allocating = .init(arena.allocator());
        try baked.layout.write(&out.writer);
        layout.* = out.written();
        buffer.* = baked.buffer;
    }
    try std.testing.expectEqualStrings(written[0], written[1]);
    try std.testing.expectEqualSlices(u8, buffers[0], buffers[1]);
}

test "what the baker cannot show as the model means is refused by name" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectError(error.GltfModelUnrecognized, bake(a, "not a model", .none, "model", .{}));
    try std.testing.expectError(error.ModelInvalid, bakeModel(TestModel{ .indices = &.{ 0, 1, 4 } }, a));
    try std.testing.expectError(error.ModelInvalid, bakeModel(TestModel{ .indices = &.{ 0, 1, 2, 3 } }, a));
    // 32-bit indices two bytes past a multiple of four, which cgltf would read in place.
    try std.testing.expectError(error.ModelInvalid, bakeModel(TestModel{ .index_padding = 2 }, a));
    _ = try bakeModel(TestModel{ .index_padding = 4 }, a);
    try std.testing.expectError(error.ModelExtensionUnsupported, bakeModel(TestModel{ .extra = ",\"extensionsRequired\":[\"KHR_draco_mesh_compression\"],\"extensionsUsed\":[\"KHR_draco_mesh_compression\"]" }, a));
    try std.testing.expectError(error.ModelHasNoScene, bake(a, "{\"asset\":{\"version\":\"2.0\"}}", .none, "model", .{}));
    try std.testing.expectError(error.ModelHasNoTriangles, bakeModel(TestModel{ .nodes = "[{}]" }, a));
    try std.testing.expectError(error.ModelPrimitiveNotTriangles, bakeModel(TestModel{ .mode = 1 }, a));
    try std.testing.expectError(error.ModelMaterialBlended, bakeModel(TestModel{ .material = "{\"alphaMode\":\"BLEND\"}" }, a));
    try std.testing.expectError(error.ModelValuesInvalid, bakeModel(TestModel{ .material = "{\"pbrMetallicRoughness\":{\"roughnessFactor\":1e39}}" }, a));
    try std.testing.expectError(error.ModelValuesInvalid, bakeModel(TestModel{ .positions = &.{ .{ 0, 1, 0 }, .{ 1, 1, 0 }, .{ 1, 0, 0 }, .{ 0, std.math.inf(f32), 0 } } }, a));
    try std.testing.expectError(error.ModelValuesInvalid, bakeModel(TestModel{ .texcoords = &.{ .{ 0, 0 }, .{ 1, 0 }, .{ 1, std.math.nan(f32) }, .{ 0, 1 } } }, a));
    // Each finite, but further apart than a float holds.
    const max = std.math.floatMax(f32);
    try std.testing.expectError(error.ModelValuesInvalid, bakeModel(TestModel{ .positions = &.{ .{ -max, 1, 0 }, .{ max, 1, 0 }, .{ 1, 0, 0 }, .{ 0, 0, 0 } } }, a));
    const textured = "{\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0}}}";
    try std.testing.expectError(error.ModelTexturedWithoutTexcoords, bakeModel(TestModel{ .texcoords = null, .material = textured, .extra = ",\"textures\":[{\"source\":0}]" ++ test_images }, a));
    try std.testing.expectError(error.ModelTexcoordSetUnsupported, bakeModel(TestModel{
        .material = "{\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0,\"texCoord\":1}}}",
        .extra = ",\"textures\":[{\"source\":0}]" ++ test_images,
    }, a));
    try std.testing.expectError(error.ModelImageFormatUnsupported, bakeModel(TestModel{ .material = textured, .extra = ",\"textures\":[{\"source\":0}],\"images\":[{\"uri\":\"data:image/gif;base64,R0lGODlh\"}]" }, a));
    try std.testing.expectError(error.ModelImageFormatUnsupported, bakeModel(TestModel{ .material = textured, .extra = ",\"textures\":[{}]" }, a));
}

test "a primitive counting more vertices than a u32 is refused before anything is read" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    // An accessor with no buffer view is zeros, so its count costs the file nothing.
    const model =
        \\{"asset":{"version":"2.0"},"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0}],
        \\"meshes":[{"primitives":[{"attributes":{"POSITION":0}}]}],
        \\"accessors":[{"componentType":5126,"count":4294967298,"type":"VEC3"}]}
    ;
    try std.testing.expectError(error.ModelTooLarge, bake(arena.allocator(), model, .none, "model", .{}));
}

test "any model the fuzzer chooses and edits bakes to what the format accepts, buffer included" {
    // The corpus's empty input is a textured, normal-mapped quad with no tangents under a mirrored
    // child, every value its typical one and no byte edited. A mesh the baker writes that the loader
    // refuses — an index past the vertices, a submesh past the indices, a factor or a bound that is not
    // finite — fails here.
    try std.testing.fuzz({}, bakeChosenModel, .{ .corpus = &.{""} });
}

fn bakeChosenModel(_: void, smith: *std.testing.Smith) anyerror!void {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const quad: TestModel = .{};
    var positions = quad.positions[0..4].*;
    var normals = quad.normals.?[0..4].*;
    var texcoords = quad.texcoords.?[0..4].*;
    var tangents: [4][4]f32 = @splat(.{ 1, 0, 0, 1 });
    for (&positions, &normals, &texcoords, &tangents) |*position, *normal, *texcoord, *tangent| {
        for (position) |*value| value.* = test_model.chooseFloat(smith, value.*);
        for (normal) |*value| value.* = test_model.chooseFloat(smith, value.*);
        for (texcoord) |*value| value.* = test_model.chooseFloat(smith, value.*);
        for (tangent) |*value| value.* = test_model.chooseFloat(smith, value.*);
    }
    var indices = quad.indices.?[0..6].*;
    // Now and then past the last vertex.
    for (&indices) |*index| if (smith.value(bool)) {
        index.* = smith.valueRangeAtMost(u32, 0, 5);
    };
    const material = try std.fmt.allocPrint(arena,
        \\{{"pbrMetallicRoughness":{{"baseColorTexture":{{"index":0}},"metallicFactor":{s},"roughnessFactor":{s}}},
        \\ "normalTexture":{{"index":1,"scale":{s}}},"alphaMode":"MASK","alphaCutoff":{s},"emissiveFactor":[{s},0,0]}}
    , .{ try test_model.chooseNumber(arena, smith, "0"), try test_model.chooseNumber(arena, smith, "1"), try test_model.chooseNumber(arena, smith, "1"), try test_model.chooseNumber(arena, smith, "0.5"), try test_model.chooseNumber(arena, smith, "0") });
    const nodes = try std.fmt.allocPrint(arena, "[{{\"children\":[1],\"scale\":[{s},{s},{s}]}},{{\"mesh\":0,\"scale\":[-1,1,1]}}]", .{
        try test_model.chooseNumber(arena, smith, "2"), try test_model.chooseNumber(arena, smith, "2"), try test_model.chooseNumber(arena, smith, "2"),
    });
    const built = try (TestModel{
        .positions = &positions,
        .normals = if (smith.value(bool)) null else &normals,
        .tangents = if (smith.value(bool)) &tangents else null,
        .texcoords = &texcoords,
        .indices = &indices,
        .material = material,
        .extra = ",\"textures\":[{\"source\":0},{\"source\":1}]" ++ test_images,
        .nodes = nodes,
    }).build(arena);

    // Then a few bytes overwritten and the file cut, for what the values cannot reach: its structure.
    const bytes = try arena.dupe(u8, built.file);
    for (0..smith.valueRangeAtMost(u8, 0, 8)) |_| {
        const at = smith.index(bytes.len);
        const len = @min(smith.valueRangeAtMost(u8, 1, 4), bytes.len - at);
        smith.bytes(bytes[at..][0..len]);
    }
    const edited = bytes[0 .. bytes.len - smith.valueRangeAtMost(u32, 0, @intCast(bytes.len))];
    const baked = bake(arena, edited, .none, "model", .{}) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => return,
    };
    try baked.layout.validate();
    try baked.layout.validateBuffer(baked.buffer);
}

test {
    _ = @import("../model/model.zig");
    _ = @import("meshopt.zig");
}

//! A glTF 2.0 model baked into an `asset.MeshLayout`: its default scene's meshes, each node's placement
//! in their vertices, in egg-9's space (`convert.zig`), its materials and the images they name written
//! as they are, as pages beside the layout.
//!
//! What it cannot show as the model means is refused by name rather than baked wrong: a primitive of
//! points or lines, a blended material, an extension the model requires, an image that is no PNG or
//! JPEG, a texture reading a second set of texture coordinates or none.

const std = @import("std");
const asset = @import("asset");

const Gltf = @import("Gltf.zig");
const convert = @import("convert.zig");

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

pub const Page = struct {
    name: []const u8,
    bytes: []const u8,
};

/// Bakes `source`, a `.gltf` or `.glb` file, reading what it names beside it through `files`, its
/// buffer and pages named after `name`: `<name>.bin`, `<name>_<image>.png` or `.jpg`. Everything
/// returned is in `arena`, the same bytes for the same model on every bake.
pub fn bake(arena: std.mem.Allocator, source: []const u8, files: Gltf.Files, name: []const u8) BakeError!Baked {
    const model = try Gltf.open(source, files);
    defer model.close();
    if (model.countRequiredExtensions() > 0) return error.ModelExtensionUnsupported;
    const scene = model.findScene() orelse return error.ModelHasNoScene;

    var baking: Baking = .{ .arena = arena, .model = model, .files = files, .name = name };
    // Depth first, each node before its children and each list in its order: a stack, pushed reversed.
    var stack: std.ArrayList(usize) = .empty;
    try pushReversed(arena, &stack, try model.listSceneNodes(arena, scene));
    while (stack.pop()) |node| {
        try pushReversed(arena, &stack, try model.listChildren(arena, node));
        const mesh = model.nodeMesh(node) orelse continue;
        const world = model.computeNodeWorld(node);
        for (0..model.countPrimitives(mesh)) |index| try baking.addPrimitive(mesh, index, world);
    }
    if (baking.submeshes.items.len == 0) return error.ModelHasNoTriangles;

    var bounds = baking.submeshes.items[0].bounds;
    for (baking.submeshes.items[1..]) |submesh| bounds = merge(bounds, submesh.bounds);
    const vertices = baking.mesh.vertices.items;
    const indices = baking.mesh.indices.items;
    const buffer = try arena.alloc(u8, vertices.len * @sizeOf(MeshLayout.Vertex) + indices.len * @sizeOf(u32));
    var writer: std.Io.Writer = .fixed(buffer);
    for (vertices) |*vertex| {
        for (@as(*const [12]u32, @ptrCast(vertex))) |bits| writer.writeInt(u32, bits, .little) catch unreachable;
    }
    for (indices) |index| writer.writeInt(u32, index, .little) catch unreachable;

    return .{
        .layout = .{
            .buffer = try std.fmt.allocPrint(arena, "{s}.bin", .{name}),
            .vertex_count = @intCast(vertices.len),
            .index_count = @intCast(indices.len),
            .bounds = bounds,
            .submeshes = baking.submeshes.items,
            .materials = baking.materials.items,
            .textures = baking.textures.items,
        },
        .buffer = buffer,
        .pages = baking.pages.items,
    };
}

fn pushReversed(arena: std.mem.Allocator, stack: *std.ArrayList(usize), nodes: []const usize) std.mem.Allocator.Error!void {
    var at = nodes.len;
    while (at > 0) {
        at -= 1;
        try stack.append(arena, nodes[at]);
    }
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
    /// glTF's texture and the colour space a role reads it in, to the layout's.
    texture_indices: std.AutoHashMapUnmanaged(struct { usize, asset.texture.ColorSpace }, u32) = .empty,
    /// glTF's image to its page's name.
    page_names: std.AutoHashMapUnmanaged(usize, []const u8) = .empty,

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
            .first_index = @intCast(first_index),
            .index_count = @intCast(added.len),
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

    /// The layout's texture for glTF's read in `color_space` — colour sRGB, data linear — made the first
    /// time a material names it so. One image read both ways is two textures of one page.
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
        const texture: MeshLayout.Texture = .{
            .page = try self.resolvePage(@intCast(from.image)),
            .color_space = color_space,
            .filter = if (from.mag_filter == nearest) .nearest else .linear,
            .wrap_u = convertWrap(from.wrap_s),
            .wrap_v = convertWrap(from.wrap_t),
            .mipmaps = from.min_filter != nearest and from.min_filter != linear,
        };
        const resolved: u32 = @intCast(self.textures.items.len);
        try self.textures.append(self.arena, texture);
        try self.texture_indices.put(self.arena, .{ index, color_space }, resolved);
        return resolved;
    }

    /// The page holding glTF's image, its bytes as they are, written the first time a texture names it.
    fn resolvePage(self: *Baking, image: usize) BakeError![]const u8 {
        if (self.page_names.get(image)) |found| return found;
        const bytes = try self.model.readImage(self.arena, image, self.files);
        const extension = if (std.mem.startsWith(u8, bytes, "\x89PNG\r\n\x1a\n"))
            "png"
        else if (std.mem.startsWith(u8, bytes, "\xff\xd8\xff"))
            "jpg"
        else
            return error.ModelImageFormatUnsupported;
        const name = try std.fmt.allocPrint(self.arena, "{s}_{d}.{s}", .{ self.name, image, extension });
        try self.pages.append(self.arena, .{ .name = name, .bytes = bytes });
        try self.page_names.put(self.arena, image, name);
        return name;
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

/// A hand-made model of one primitive — by default `convert.zig`'s upright quad, with normals and texture
/// coordinates and no tangents — its buffer embedded unless `buffer_file` names one beside it.
const TestModel = struct {
    positions: []const [3]f32 = &.{ .{ 0, 1, 0 }, .{ 1, 1, 0 }, .{ 1, 0, 0 }, .{ 0, 0, 0 } },
    normals: ?[]const [3]f32 = &.{ .{ 0, 0, 1 }, .{ 0, 0, 1 }, .{ 0, 0, 1 }, .{ 0, 0, 1 } },
    tangents: ?[]const [4]f32 = null,
    texcoords: ?[]const [2]f32 = &.{ .{ 0, 0 }, .{ 1, 0 }, .{ 1, 1 }, .{ 0, 1 } },
    indices: ?[]const u32 = &.{ 3, 2, 1, 1, 0, 3 },
    mode: u32 = 4,
    nodes: []const u8 = "[{\"mesh\":0}]",
    scene: []const u8 = "{\"nodes\":[0]}",
    /// Material 0's JSON, which the primitive draws in; none draws in glTF's default.
    material: ?[]const u8 = null,
    /// More of the file's members, each with its leading comma: textures, images, samplers.
    extra: []const u8 = "",
    buffer_file: ?[]const u8 = null,
    /// A `.glb` file, its buffer the binary chunk.
    glb: bool = false,
    /// Bytes before the indices in the buffer, which their view starts after.
    index_padding: usize = 0,

    /// The `.gltf` or `.glb` file, and its buffer's bytes.
    fn build(self: TestModel, arena: std.mem.Allocator) !struct { file: []const u8, buffer: []const u8 } {
        var buffer: std.Io.Writer.Allocating = .init(arena);
        var views: std.Io.Writer.Allocating = .init(arena);
        var accessors: std.Io.Writer.Allocating = .init(arena);
        var attributes: std.Io.Writer.Allocating = .init(arena);
        var count: usize = 0;
        const Add = struct {
            fn add(b: *std.Io.Writer.Allocating, v: *std.Io.Writer.Allocating, a: *std.Io.Writer.Allocating, n: *usize, floats: []const f32, items: usize, kind: []const u8, component: u32) !void {
                const offset = b.written().len;
                for (floats) |value| try b.writer.writeInt(u32, @bitCast(value), .little);
                try v.writer.print("{s}{{\"buffer\":0,\"byteOffset\":{d},\"byteLength\":{d}}}", .{ if (n.* > 0) "," else "", offset, b.written().len - offset });
                try a.writer.print("{s}{{\"bufferView\":{d},\"componentType\":{d},\"count\":{d},\"type\":\"{s}\"}}", .{ if (n.* > 0) "," else "", n.*, component, items, kind });
                n.* += 1;
            }
        };
        const attribute_names = .{ "POSITION", "NORMAL", "TANGENT", "TEXCOORD_0" };
        const values = .{ @as(?[]const [3]f32, self.positions), self.normals, self.tangents, self.texcoords };
        const kinds = .{ "VEC3", "VEC3", "VEC4", "VEC2" };
        inline for (attribute_names, values, kinds) |attribute, maybe, kind| if (maybe) |items| {
            try attributes.writer.print("{s}\"{s}\":{d}", .{ if (attributes.written().len > 0) "," else "", attribute, count });
            try Add.add(&buffer, &views, &accessors, &count, @ptrCast(items), items.len, kind, 5126);
        };
        var primitive: std.Io.Writer.Allocating = .init(arena);
        try primitive.writer.print("{{\"attributes\":{{{s}}},\"mode\":{d}", .{ attributes.written(), self.mode });
        if (self.indices) |indices| {
            try primitive.writer.print(",\"indices\":{d}", .{count});
            try buffer.writer.splatByteAll(0, self.index_padding);
            try Add.add(&buffer, &views, &accessors, &count, @ptrCast(indices), indices.len, "SCALAR", 5125);
        }
        if (self.material != null) try primitive.writer.writeAll(",\"material\":0");
        try primitive.writer.writeAll("}");

        const uri = if (self.glb)
            ""
        else if (self.buffer_file) |name|
            try std.fmt.allocPrint(arena, "\"uri\":\"{s}\",", .{name})
        else
            try std.fmt.allocPrint(arena, "\"uri\":\"data:application/octet-stream;base64,{b64}\",", .{buffer.written()});
        const json = try std.fmt.allocPrint(arena,
            \\{{"asset":{{"version":"2.0"}},"scene":0,"scenes":[{s}],"nodes":{s},
            \\"meshes":[{{"primitives":[{s}]}}],"accessors":[{s}],"bufferViews":[{s}],
            \\"buffers":[{{{s}"byteLength":{d}}}],"materials":[{s}]{s}}}
        , .{ self.scene, self.nodes, primitive.written(), accessors.written(), views.written(), uri, buffer.written().len, self.material orelse "", self.extra });
        if (!self.glb) return .{ .file = json, .buffer = buffer.written() };

        // The container: a header, then the JSON chunk and the binary chunk, each padded to four bytes.
        const json_length = std.mem.alignForward(usize, json.len, 4);
        const bin_length = std.mem.alignForward(usize, buffer.written().len, 4);
        var glb: std.Io.Writer.Allocating = .init(arena);
        try glb.writer.writeAll("glTF");
        try glb.writer.writeInt(u32, 2, .little);
        try glb.writer.writeInt(u32, @intCast(12 + 8 + json_length + 8 + bin_length), .little);
        try glb.writer.writeInt(u32, @intCast(json_length), .little);
        try glb.writer.writeAll("JSON");
        try glb.writer.writeAll(json);
        try glb.writer.splatByteAll(' ', json_length - json.len);
        try glb.writer.writeInt(u32, @intCast(bin_length), .little);
        try glb.writer.writeAll("BIN\x00");
        try glb.writer.writeAll(buffer.written());
        try glb.writer.splatByteAll(0, bin_length - buffer.written().len);
        return .{ .file = glb.written(), .buffer = buffer.written() };
    }

    fn bake(self: TestModel, arena: std.mem.Allocator) !Baked {
        return mesh_bake(arena, (try self.build(arena)).file, .none, "model");
    }
};

const mesh_bake = bake;

/// Two images as data URIs — a PNG's and a JPEG's signatures, which is all the baker reads of one.
const test_images =
    \\,"images":[{"uri":"data:image/png;base64,iVBORw0KGgpwbmc="},{"uri":"data:image/jpeg;base64,/9j/anBn"}]
;

/// The files of a test, by name.
const TestFiles = struct {
    names: []const []const u8,
    contents: []const []const u8,

    fn files(self: *const TestFiles) Gltf.Files {
        return .{ .context = @constCast(self), .readFn = read };
    }

    fn read(context: ?*anyopaque, name: []const u8) Gltf.Files.ReadError![]const u8 {
        const self: *const TestFiles = @ptrCast(@alignCast(context.?));
        for (self.names, self.contents) |known, bytes| if (std.mem.eql(u8, known, name)) return bytes;
        return error.ModelFileUnreadable;
    }
};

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
    const baked = try (TestModel{}).bake(arena.allocator());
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
    const baked = try (TestModel{
        .material = "{\"normalTexture\":{\"index\":0}}",
        .extra = ",\"textures\":[{\"source\":0}]" ++ test_images,
    }).bake(arena.allocator());
    const read = try readBuffer(arena.allocator(), baked);
    try std.testing.expectEqual(@as(usize, 4), read.vertices.len);
    try convert.testing.expectFormatInvariants(read.vertices, read.indices, .{ 0, 1, 0 });
}

test "tangents in the file are kept, and their green points up the image too" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const baked = try (TestModel{
        .tangents = &.{ .{ 1, 0, 0, 1 }, .{ 1, 0, 0, 1 }, .{ 1, 0, 0, 1 }, .{ 1, 0, 0, 1 } },
        .material = "{\"normalTexture\":{\"index\":0,\"scale\":0.5}}",
        .extra = ",\"textures\":[{\"source\":0}]" ++ test_images,
    }).bake(arena.allocator());
    const read = try readBuffer(arena.allocator(), baked);
    try std.testing.expectEqual(@as(f32, 0.5), baked.layout.materials[0].normal_scale);
    try convert.testing.expectFormatInvariants(read.vertices, read.indices, .{ 0, 1, 0 });
}

test "a primitive with no normals is flat, a corner per triangle, and its tangents ignored" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const baked = try (TestModel{
        .normals = null,
        // Tangents pointing nowhere useful, which glTF says are ignored without normals.
        .tangents = &.{ .{ 0, 1, 0, 1 }, .{ 0, 1, 0, 1 }, .{ 0, 1, 0, 1 }, .{ 0, 1, 0, 1 } },
        .material = "{\"normalTexture\":{\"index\":0}}",
        .extra = ",\"textures\":[{\"source\":0}]" ++ test_images,
    }).bake(arena.allocator());
    const read = try readBuffer(arena.allocator(), baked);
    for (read.vertices) |vertex| try std.testing.expectEqual([3]f32{ 0, 0, -1 }, vertex.normal);
    try convert.testing.expectFormatInvariants(read.vertices, read.indices, .{ 0, 1, 0 });
}

test "a hierarchy is flattened depth first, each node placed by its parents, a mirrored one turned round" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const baked = try (TestModel{
        .nodes = "[{\"children\":[1],\"translation\":[10,0,0]},{\"mesh\":0,\"translation\":[0,5,0]},{\"mesh\":0,\"scale\":[-1,1,1]}]",
        .scene = "{\"nodes\":[0,2]}",
    }).bake(arena.allocator());
    const read = try readBuffer(arena.allocator(), baked);
    try std.testing.expectEqual(@as(usize, 2), baked.layout.submeshes.len);
    // The child under its parent: the quad moved by (10, 5, 0).
    try std.testing.expectEqual(MeshLayout.Bounds{ .min = .{ 10, 5, 0 }, .max = .{ 11, 6, 0 } }, baked.layout.submeshes[0].bounds);
    // The mirrored root: x from -1 to 0.
    try std.testing.expectEqual(MeshLayout.Bounds{ .min = .{ -1, 0, 0 }, .max = .{ 0, 1, 0 } }, baked.layout.submeshes[1].bounds);
    try std.testing.expectEqual(MeshLayout.Bounds{ .min = .{ -1, 0, 0 }, .max = .{ 11, 6, 0 } }, baked.layout.bounds);
    try convert.testing.expectFormatInvariants(read.vertices, read.indices, .{ 0, 1, 0 });
}

test "each texture is read in its role's colour space, one image read both ways two textures of one page" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const baked = try (TestModel{
        .material =
        \\{"pbrMetallicRoughness":{"baseColorTexture":{"index":0}},"normalTexture":{"index":0},
        \\ "occlusionTexture":{"index":0,"strength":0.25},"emissiveTexture":{"index":1},"alphaMode":"MASK","doubleSided":true}
        ,
        .extra = ",\"textures\":[{\"source\":0},{\"source\":1,\"sampler\":0}]" ++
            ",\"samplers\":[{\"magFilter\":9728,\"minFilter\":9729,\"wrapS\":33071,\"wrapT\":33648}]" ++ test_images,
    }).bake(arena.allocator());
    const textures = baked.layout.textures;
    try std.testing.expectEqual(@as(usize, 3), textures.len);
    try std.testing.expectEqualStrings("model_0.png", textures[0].page);
    try std.testing.expectEqual(asset.texture.ColorSpace.srgb, textures[0].color_space);
    try std.testing.expectEqualStrings("model_0.png", textures[1].page);
    try std.testing.expectEqual(asset.texture.ColorSpace.linear, textures[1].color_space);
    try std.testing.expectEqual(MeshLayout.Texture{ .page = textures[2].page, .color_space = .srgb, .filter = .nearest, .wrap_u = .clamp_to_edge, .wrap_v = .mirrored_repeat, .mipmaps = false }, textures[2]);
    try std.testing.expectEqualStrings("model_1.jpg", textures[2].page);
    const material = baked.layout.materials[0];
    try std.testing.expectEqual(@as(?u32, 0), material.base_color_texture);
    try std.testing.expectEqual(@as(?u32, 1), material.normal_texture);
    try std.testing.expectEqual(@as(?u32, 1), material.occlusion_texture);
    try std.testing.expectEqual(@as(?u32, 2), material.emissive_texture);
    try std.testing.expectEqual(@as(f32, 0.25), material.occlusion_strength);
    try std.testing.expectEqual(MeshLayout.Alpha.mask, material.alpha);
    try std.testing.expect(material.double_sided);
    try std.testing.expectEqual(@as(usize, 2), baked.pages.len);
    try std.testing.expectEqualStrings("\x89PNG\r\n\x1a\npng", baked.pages[0].bytes);
}

test "a buffer and an image beside the model are read through its files, their names decoded" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const model: TestModel = .{
        .buffer_file = "quad%20data.bin",
        .material = "{\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0}}}",
        .extra = ",\"textures\":[{\"source\":0}],\"images\":[{\"uri\":\"colour%20map.png\"}]",
    };
    const built = try model.build(arena.allocator());
    const files: TestFiles = .{ .names = &.{ "quad data.bin", "colour map.png" }, .contents = &.{ built.buffer, "\x89PNG\r\n\x1a\nfile" } };
    const baked = try bake(arena.allocator(), built.file, files.files(), "model");
    try std.testing.expectEqualStrings("\x89PNG\r\n\x1a\nfile", baked.pages[0].bytes);
    _ = try readBuffer(arena.allocator(), baked);
    // With no files, or a name reaching out of the model's directory, it is refused.
    try std.testing.expectError(error.ModelFileUnreadable, bake(arena.allocator(), built.file, .none, "model"));
    const escaping = try (TestModel{ .buffer_file = "../quad.bin" }).build(arena.allocator());
    try std.testing.expectError(error.ModelFileNotBeside, bake(arena.allocator(), escaping.file, files.files(), "model"));
}

test "corners all at one point under a normal texture keep the placeholder tangent, where MikkTSpace has no extent to divide by" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const baked = try (TestModel{
        .positions = &.{ .{ 2, 3, 4 }, .{ 2, 3, 4 }, .{ 2, 3, 4 }, .{ 2, 3, 4 } },
        .material = "{\"normalTexture\":{\"index\":0}}",
        .extra = ",\"textures\":[{\"source\":0}]" ++ test_images,
    }).bake(arena.allocator());
    const read = try readBuffer(arena.allocator(), baked);
    // +x and +1 in glTF's space, relabelled: +x and -1.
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
        // Anticlockwise from outside: u, v, n is right-handed for a + face, so a − face turns back.
        const order: [6]u32 = if (sign > 0) .{ 0, 1, 2, 2, 3, 0 } else .{ 0, 2, 1, 2, 0, 3 };
        for (order, 0..) |corner, at| indices[face * 6 + at] = @intCast(face * 4 + corner);
        face += 1;
    };
    const baked = try (TestModel{
        .positions = &positions,
        .normals = &normals,
        .texcoords = &texcoords,
        .indices = &indices,
        .material = "{\"normalTexture\":{\"index\":0}}",
        .extra = ",\"textures\":[{\"source\":0}]" ++ test_images,
    }).bake(arena.allocator());
    _ = try readBuffer(arena.allocator(), baked);
}

test "a glb's own buffer is read as an embedded one is, wherever its bytes sit in memory" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const built = try (TestModel{ .glb = true }).build(arena.allocator());
    // One byte off any alignment the allocator gave: cgltf reads the chunk's values in place.
    const shifted = try arena.allocator().alloc(u8, built.file.len + 1);
    @memcpy(shifted[1..], built.file);
    const baked = try bake(arena.allocator(), shifted[1..], .none, "model");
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
        const baked = try model.bake(arena.allocator());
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
    try std.testing.expectError(error.NotAGltfModel, bake(a, "not a model", .none, "model"));
    try std.testing.expectError(error.ModelInvalid, (TestModel{ .indices = &.{ 0, 1, 4 } }).bake(a));
    try std.testing.expectError(error.ModelInvalid, (TestModel{ .indices = &.{ 0, 1, 2, 3 } }).bake(a));
    // 32-bit indices two bytes past a multiple of four, which cgltf would read in place.
    try std.testing.expectError(error.ModelInvalid, (TestModel{ .index_padding = 2 }).bake(a));
    _ = try (TestModel{ .index_padding = 4 }).bake(a);
    try std.testing.expectError(error.ModelExtensionUnsupported, (TestModel{ .extra = ",\"extensionsRequired\":[\"KHR_draco_mesh_compression\"],\"extensionsUsed\":[\"KHR_draco_mesh_compression\"]" }).bake(a));
    try std.testing.expectError(error.ModelHasNoScene, bake(a, "{\"asset\":{\"version\":\"2.0\"}}", .none, "model"));
    try std.testing.expectError(error.ModelHasNoTriangles, (TestModel{ .nodes = "[{}]" }).bake(a));
    try std.testing.expectError(error.ModelPrimitiveNotTriangles, (TestModel{ .mode = 1 }).bake(a));
    try std.testing.expectError(error.ModelMaterialBlended, (TestModel{ .material = "{\"alphaMode\":\"BLEND\"}" }).bake(a));
    try std.testing.expectError(error.ModelValuesInvalid, (TestModel{ .material = "{\"pbrMetallicRoughness\":{\"roughnessFactor\":1e39}}" }).bake(a));
    try std.testing.expectError(error.ModelValuesInvalid, (TestModel{ .positions = &.{ .{ 0, 1, 0 }, .{ 1, 1, 0 }, .{ 1, 0, 0 }, .{ 0, std.math.inf(f32), 0 } } }).bake(a));
    try std.testing.expectError(error.ModelValuesInvalid, (TestModel{ .texcoords = &.{ .{ 0, 0 }, .{ 1, 0 }, .{ 1, std.math.nan(f32) }, .{ 0, 1 } } }).bake(a));
    // Each finite, but further apart than a float holds.
    const max = std.math.floatMax(f32);
    try std.testing.expectError(error.ModelValuesInvalid, (TestModel{ .positions = &.{ .{ -max, 1, 0 }, .{ max, 1, 0 }, .{ 1, 0, 0 }, .{ 0, 0, 0 } } }).bake(a));
    const textured = "{\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0}}}";
    try std.testing.expectError(error.ModelTexturedWithoutTexcoords, (TestModel{ .texcoords = null, .material = textured, .extra = ",\"textures\":[{\"source\":0}]" ++ test_images }).bake(a));
    try std.testing.expectError(error.ModelTexcoordSetUnsupported, (TestModel{
        .material = "{\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0,\"texCoord\":1}}}",
        .extra = ",\"textures\":[{\"source\":0}]" ++ test_images,
    }).bake(a));
    try std.testing.expectError(error.ModelImageFormatUnsupported, (TestModel{ .material = textured, .extra = ",\"textures\":[{\"source\":0}],\"images\":[{\"uri\":\"data:image/gif;base64,R0lGODlh\"}]" }).bake(a));
    try std.testing.expectError(error.ModelImageFormatUnsupported, (TestModel{ .material = textured, .extra = ",\"textures\":[{}]" }).bake(a));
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
    try std.testing.expectError(error.ModelTooLarge, bake(arena.allocator(), model, .none, "model"));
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
        for (position) |*value| value.* = chooseFloat(smith, value.*);
        for (normal) |*value| value.* = chooseFloat(smith, value.*);
        for (texcoord) |*value| value.* = chooseFloat(smith, value.*);
        for (tangent) |*value| value.* = chooseFloat(smith, value.*);
    }
    var indices = quad.indices.?[0..6].*;
    // Now and then past the last vertex.
    for (&indices) |*index| if (smith.value(bool)) {
        index.* = smith.valueRangeAtMost(u32, 0, 5);
    };
    const material = try std.fmt.allocPrint(arena,
        \\{{"pbrMetallicRoughness":{{"baseColorTexture":{{"index":0}},"metallicFactor":{s},"roughnessFactor":{s}}},
        \\ "normalTexture":{{"index":1,"scale":{s}}},"alphaMode":"MASK","alphaCutoff":{s},"emissiveFactor":[{s},0,0]}}
    , .{ try chooseNumber(arena, smith, "0"), try chooseNumber(arena, smith, "1"), try chooseNumber(arena, smith, "1"), try chooseNumber(arena, smith, "0.5"), try chooseNumber(arena, smith, "0") });
    const nodes = try std.fmt.allocPrint(arena, "[{{\"children\":[1],\"scale\":[{s},{s},{s}]}},{{\"mesh\":0,\"scale\":[-1,1,1]}}]", .{
        try chooseNumber(arena, smith, "2"), try chooseNumber(arena, smith, "2"), try chooseNumber(arena, smith, "2"),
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
    const baked = bake(arena, edited, .none, "model") catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => return,
    };
    try baked.layout.validate();
    try baked.layout.validateBuffer(baked.buffer);
}

/// `typical` unless the fuzzer chooses a fraction, or any bits at all — infinities and NaNs among them.
fn chooseFloat(smith: *std.testing.Smith, typical: f32) f32 {
    return switch (smith.index(3)) {
        0 => typical,
        1 => @as(f32, @floatFromInt(smith.value(u16))) / 256 - 128,
        else => smith.value(f32),
    };
}

/// A JSON number: `typical` unless the fuzzer chooses a fraction, any finite float's bits, or one past
/// what a float holds — which JSON can say and a float cannot.
fn chooseNumber(arena: std.mem.Allocator, smith: *std.testing.Smith, typical: []const u8) std.mem.Allocator.Error![]const u8 {
    return switch (smith.index(4)) {
        0 => typical,
        1 => std.fmt.allocPrint(arena, "{d}", .{@as(f32, @floatFromInt(smith.value(u16))) / 256 - 128}),
        2 => blk: {
            const value = smith.value(f32);
            break :blk if (std.math.isFinite(value)) std.fmt.allocPrint(arena, "{e}", .{value}) else "0";
        },
        else => "1e39",
    };
}

test {
    _ = @import("Gltf.zig");
    _ = @import("convert.zig");
}

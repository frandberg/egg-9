//! A glTF 2.0 model, through `gltf_shim.c` — cgltf behind a narrow C interface, its functions and the
//! structs it fills declared here by hand. Opened from memory; the files it names beside it are read
//! through `Files`, so the build and the baker resolve a name alike (`asset.gltf`).

const std = @import("std");
const asset = @import("asset");
const convert = @import("convert.zig");

const Gltf = @This();

handle: *Model,

const Model = opaque {};

const ReadFn = *const fn (context: ?*anyopaque, path: [*:0]const u8, data: *[*]const u8, size: *usize) callconv(.c) c_int;

extern fn egg9_gltf_open(data: [*]const u8, size: usize, read: ReadFn, context: ?*anyopaque, out: **Model) c_int;
extern fn egg9_gltf_close(model: *Model) void;
extern fn egg9_gltf_required_extension_count(model: *const Model) usize;
extern fn egg9_gltf_scene(model: *const Model) c_long;
extern fn egg9_gltf_scene_node_count(model: *const Model, scene: usize) usize;
extern fn egg9_gltf_scene_node(model: *const Model, scene: usize, index: usize) usize;
extern fn egg9_gltf_node_child_count(model: *const Model, node: usize) usize;
extern fn egg9_gltf_node_child(model: *const Model, node: usize, index: usize) usize;
extern fn egg9_gltf_node_mesh(model: *const Model, node: usize) c_long;
extern fn egg9_gltf_node_world(model: *const Model, node: usize, out: *[16]f32) void;
extern fn egg9_gltf_primitive_count(model: *const Model, mesh: usize) usize;
extern fn egg9_gltf_primitive_info(model: *const Model, mesh: usize, index: usize, out: *Primitive) void;
extern fn egg9_gltf_read_attribute(model: *const Model, mesh: usize, index: usize, attribute: c_int, out: [*]f32, count: usize) c_int;
extern fn egg9_gltf_read_indices(model: *const Model, mesh: usize, index: usize, out: [*]u32, count: usize) c_int;
extern fn egg9_gltf_material_count(model: *const Model) usize;
extern fn egg9_gltf_material_info(model: *const Model, index: usize, out: *Material) void;
extern fn egg9_gltf_texture_info(model: *const Model, index: usize, out: *Texture) void;
extern fn egg9_gltf_image(model: *const Model, index: usize, bytes: *?[*]const u8, size: *usize, uri: *?[*:0]const u8) c_int;
extern fn egg9_mikk_generate(positions: [*]const f32, normals: [*]const f32, texcoords: [*]const f32, count: usize, tangents: [*]f32) c_int;

/// The files a model names beside it, by name relative to it: a context and the function reading one.
pub const Files = struct {
    context: ?*anyopaque,
    readFn: *const fn (context: ?*anyopaque, name: []const u8) ReadError![]const u8,

    /// What reading fails with: a file that cannot be read, and out of memory.
    pub const ReadError = std.mem.Allocator.Error || error{ModelFileUnreadable};

    /// No files: a model naming one is refused.
    pub const none: Files = .{ .context = null, .readFn = readNone };

    fn readNone(_: ?*anyopaque, _: []const u8) ReadError![]const u8 {
        return error.ModelFileUnreadable;
    }

    /// `name`'s bytes — refused when it is not beside the model (`asset.gltf.isFileBeside`).
    pub fn read(self: Files, name: []const u8) FileError![]const u8 {
        if (!asset.gltf.isFileBeside(name)) return error.ModelFileNotBeside;
        return self.readFn(self.context, name);
    }
};

/// What reading a file the model names fails with: `Files.ReadError`, and a name reaching outside the
/// model's directory.
pub const FileError = Files.ReadError || error{ModelFileNotBeside};

/// What `open` fails with: bytes that are no glTF, a model cgltf finds invalid — an accessor past its
/// buffer, an index past its vertices — and what reading a file it names fails with.
pub const OpenError = FileError || error{ GltfModelUnrecognized, ModelInvalid };

/// The state the read thunk carries through C: the files, and the first error reading them.
const Reader = struct {
    files: Files,
    failed: ?FileError = null,

    fn read(context: ?*anyopaque, path: [*:0]const u8, data: *[*]const u8, size: *usize) callconv(.c) c_int {
        const reader: *Reader = @ptrCast(@alignCast(context.?));
        const bytes = reader.files.read(std.mem.span(path)) catch |err| {
            reader.failed = reader.failed orelse err;
            return if (err == error.OutOfMemory) 2 else 1;
        };
        data.* = bytes.ptr;
        size.* = bytes.len;
        return 0;
    }
};

/// `bytes`, a `.gltf` or `.glb` file, and every buffer it names read through `files`; the model keeps
/// copies of both, so neither need outlive the call.
pub fn open(bytes: []const u8, files: Files) OpenError!Gltf {
    var reader: Reader = .{ .files = files };
    var handle: *Model = undefined;
    return switch (egg9_gltf_open(bytes.ptr, bytes.len, Reader.read, &reader, &handle)) {
        0 => .{ .handle = handle },
        1 => error.GltfModelUnrecognized,
        2 => reader.failed orelse error.OutOfMemory,
        3 => error.ModelInvalid,
        4 => reader.failed orelse error.ModelFileUnreadable,
        else => unreachable,
    };
}

pub fn close(self: Gltf) void {
    egg9_gltf_close(self.handle);
}

/// How many extensions the model says a reader must support to show it.
pub fn countRequiredExtensions(self: Gltf) usize {
    return egg9_gltf_required_extension_count(self.handle);
}

/// The scene the model shows — its default, else its first — or `null` when it has none.
pub fn findScene(self: Gltf) ?usize {
    const scene = egg9_gltf_scene(self.handle);
    return if (scene < 0) null else @intCast(scene);
}

/// The scene's root nodes, in its order.
pub fn listSceneNodes(self: Gltf, allocator: std.mem.Allocator, scene: usize) std.mem.Allocator.Error![]usize {
    const nodes = try allocator.alloc(usize, egg9_gltf_scene_node_count(self.handle, scene));
    for (nodes, 0..) |*node, index| node.* = egg9_gltf_scene_node(self.handle, scene, index);
    return nodes;
}

/// A node's children, in its order. cgltf refuses a node with two parents, so nodes make a forest.
pub fn listChildren(self: Gltf, allocator: std.mem.Allocator, node: usize) std.mem.Allocator.Error![]usize {
    const children = try allocator.alloc(usize, egg9_gltf_node_child_count(self.handle, node));
    for (children, 0..) |*child, index| child.* = egg9_gltf_node_child(self.handle, node, index);
    return children;
}

/// A primitive of the scene's, and where its node puts it: glTF's column-major matrix.
pub const PlacedPrimitive = struct { mesh: usize, index: usize, world: [16]f32 };

/// Every primitive `scene` shows, in the order a bake meets them: depth first, each node before its
/// children and each list in its order. In `allocator`.
pub fn listScenePrimitives(self: Gltf, allocator: std.mem.Allocator, scene: usize) std.mem.Allocator.Error![]PlacedPrimitive {
    var found: std.ArrayList(PlacedPrimitive) = .empty;
    errdefer found.deinit(allocator);
    var stack: std.ArrayList(usize) = .empty;
    defer stack.deinit(allocator);
    try pushReversed(allocator, &stack, try self.listSceneNodes(allocator, scene));
    while (stack.pop()) |node| {
        try pushReversed(allocator, &stack, try self.listChildren(allocator, node));
        const mesh = self.nodeMesh(node) orelse continue;
        const world = self.computeNodeWorld(node);
        for (0..self.countPrimitives(mesh)) |index| try found.append(allocator, .{ .mesh = mesh, .index = index, .world = world });
    }
    return found.toOwnedSlice(allocator);
}

/// `nodes` onto `stack` last first, so they pop in their order. Frees `nodes`.
fn pushReversed(allocator: std.mem.Allocator, stack: *std.ArrayList(usize), nodes: []const usize) std.mem.Allocator.Error!void {
    defer allocator.free(nodes);
    var at = nodes.len;
    while (at > 0) {
        at -= 1;
        try stack.append(allocator, nodes[at]);
    }
}

pub fn nodeMesh(self: Gltf, node: usize) ?usize {
    const mesh = egg9_gltf_node_mesh(self.handle, node);
    return if (mesh < 0) null else @intCast(mesh);
}

/// Where a node is in the scene, its parents' placements applied: a column-major 4x4 matrix in glTF's
/// space.
pub fn computeNodeWorld(self: Gltf, node: usize) [16]f32 {
    var matrix: [16]f32 = undefined;
    egg9_gltf_node_world(self.handle, node, &matrix);
    return matrix;
}

pub fn countPrimitives(self: Gltf, mesh: usize) usize {
    return egg9_gltf_primitive_count(self.handle, mesh);
}

/// What a primitive holds, as the shim fills it.
pub const Primitive = extern struct {
    triangles: c_int,
    material: c_long,
    vertex_count: usize,
    indexed: c_int,
    index_count: usize,
    has_normals: c_int,
    has_tangents: c_int,
    has_texcoords: c_int,
};

pub fn primitive(self: Gltf, mesh: usize, index: usize) Primitive {
    var info: Primitive = undefined;
    egg9_gltf_primitive_info(self.handle, mesh, index, &info);
    return info;
}

pub const Attribute = enum(c_int) {
    position = 0,
    normal = 1,
    tangent = 2,
    texcoord = 3,

    pub fn Value(comptime self: Attribute) type {
        return [self.width()]f32;
    }

    fn width(self: Attribute) usize {
        return switch (self) {
            .position, .normal => 3,
            .tangent => 4,
            .texcoord => 2,
        };
    }
};

/// What reading a primitive's data fails with: an attribute or indices not of the shape glTF requires.
pub const DataError = std.mem.Allocator.Error || error{ModelInvalid};

/// A primitive's attribute, one value per vertex, in `allocator`.
pub fn readAttribute(self: Gltf, allocator: std.mem.Allocator, mesh: usize, index: usize, comptime attribute: Attribute, vertex_count: usize) DataError![]attribute.Value() {
    const values = try allocator.alloc(attribute.Value(), vertex_count);
    const floats: []f32 = @ptrCast(values);
    if (egg9_gltf_read_attribute(self.handle, mesh, index, @backingInt(attribute), floats.ptr, floats.len) != 0) return error.ModelInvalid;
    return values;
}

/// A primitive's indices, in `allocator`.
pub fn readIndices(self: Gltf, allocator: std.mem.Allocator, mesh: usize, index: usize, count: usize) DataError![]u32 {
    const indices = try allocator.alloc(u32, count);
    if (egg9_gltf_read_indices(self.handle, mesh, index, indices.ptr, count) != 0) return error.ModelInvalid;
    return indices;
}

pub fn countMaterials(self: Gltf) usize {
    return egg9_gltf_material_count(self.handle);
}

pub const TextureRef = extern struct {
    texture: c_long,
    texcoord: c_int,
    scale: f32,

    pub fn index(self: TextureRef) ?usize {
        return if (self.texture < 0) null else @intCast(self.texture);
    }
};

/// A material's metallic-roughness factors and textures, as the shim fills them.
pub const Material = extern struct {
    base_color: [4]f32,
    metallic: f32,
    roughness: f32,
    emissive: [3]f32,
    alpha_mode: AlphaMode,
    alpha_cutoff: f32,
    double_sided: c_int,
    base_color_texture: TextureRef,
    metallic_roughness_texture: TextureRef,
    normal_texture: TextureRef,
    occlusion_texture: TextureRef,
    emissive_texture: TextureRef,

    pub const AlphaMode = enum(c_int) { @"opaque" = 0, mask = 1, blend = 2 };
};

pub fn material(self: Gltf, index: usize) Material {
    var info: Material = undefined;
    egg9_gltf_material_info(self.handle, index, &info);
    return info;
}

/// A texture's image and sampler, glTF's values as the shim fills them.
pub const Texture = extern struct {
    image: c_long,
    mag_filter: c_int,
    min_filter: c_int,
    wrap_s: c_int,
    wrap_t: c_int,
};

pub fn texture(self: Gltf, index: usize) Texture {
    var info: Texture = undefined;
    egg9_gltf_texture_info(self.handle, index, &info);
    return info;
}

/// What reading an image fails with: one with no source, a `data:` URI that is not base64, and reading
/// a file it names.
pub const ImageError = FileError || error{ModelInvalid};

/// An image's bytes: from the model's buffers, a `data:` URI decoded, or a file beside the model read
/// through `files` — decoded as the build decodes it (`asset.gltf.decodeUri`). In `allocator` when
/// decoded or read; the model's own otherwise, as long as it is open.
pub fn readImage(self: Gltf, allocator: std.mem.Allocator, index: usize, files: Files) ImageError![]const u8 {
    var bytes: ?[*]const u8 = null;
    var size: usize = 0;
    var uri: ?[*:0]const u8 = null;
    if (egg9_gltf_image(self.handle, index, &bytes, &size, &uri) != 0) return error.ModelInvalid;
    if (bytes) |data| return data[0..size];
    const text = std.mem.span(uri.?);
    if (std.mem.startsWith(u8, text, "data:")) {
        const marker = ";base64,";
        const at = std.mem.indexOf(u8, text, marker) orelse return error.ModelInvalid;
        const encoded = text[at + marker.len ..];
        const decoder = std.base64.standard.Decoder;
        const decoded = try allocator.alloc(u8, decoder.calcSizeForSlice(encoded) catch return error.ModelInvalid);
        decoder.decode(decoded, encoded) catch return error.ModelInvalid;
        return decoded;
    }
    return files.read(try asset.gltf.decodeUri(allocator, text));
}

/// MikkTSpace's tangents for separate triangles — corner `i` of each slice is one corner, three to a
/// triangle — each its direction along +u and MikkTSpace's sign: `cross(normal, tangent) * sign` runs
/// along +v. In `allocator`. `null` when the corners are all at one point: MikkTSpace places them in a
/// grid by dividing by their extent, which it does not check, so every value must be finite, their
/// extent on each axis too, and one extent above 0.
pub fn generateTangents(allocator: std.mem.Allocator, positions: []const [3]f32, normals: []const [3]f32, texcoords: []const [2]f32) std.mem.Allocator.Error!?[][4]f32 {
    std.debug.assert(positions.len == normals.len and positions.len == texcoords.len and positions.len % 3 == 0);
    if (positions.len == 0) return null;
    var spread = false;
    for (convert.measureExtent(positions)) |extent| {
        std.debug.assert(std.math.isFinite(extent));
        spread = spread or extent > 0;
    }
    if (!spread) return null;
    const tangents = try allocator.alloc([4]f32, positions.len);
    if (egg9_mikk_generate(@ptrCast(positions.ptr), @ptrCast(normals.ptr), @ptrCast(texcoords.ptr), positions.len, @ptrCast(tangents.ptr)) == 0) return error.OutOfMemory;
    return tangents;
}

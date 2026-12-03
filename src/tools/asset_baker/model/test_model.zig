//! Models made by hand for the bakes' tests — glTF files of one primitive, the files beside them — and
//! the fuzzer's choice of a value. Compiled into tests alone.

const std = @import("std");
const Gltf = @import("Gltf.zig");

/// A hand-made model of one primitive — by default `convert.zig`'s upright quad, with normals and texture
/// coordinates and no tangents — its buffer embedded unless `buffer_file` names one beside it.
pub const TestModel = struct {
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
    pub fn build(self: TestModel, arena: std.mem.Allocator) !struct { file: []const u8, buffer: []const u8 } {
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
};

/// Two images as data URIs — a PNG's and a JPEG's signatures, which is all the baker reads of one.
pub const test_images =
    \\,"images":[{"uri":"data:image/png;base64,iVBORw0KGgpwbmc="},{"uri":"data:image/jpeg;base64,/9j/anBn"}]
;

/// The files of a test, by name.
pub const TestFiles = struct {
    names: []const []const u8,
    contents: []const []const u8,

    pub fn files(self: *const TestFiles) Gltf.Files {
        return .{ .context = @constCast(self), .readFn = read };
    }

    fn read(context: ?*anyopaque, name: []const u8) Gltf.Files.ReadError![]const u8 {
        const self: *const TestFiles = @ptrCast(@alignCast(context.?));
        for (self.names, self.contents) |known, bytes| if (std.mem.eql(u8, known, name)) return bytes;
        return error.ModelFileUnreadable;
    }
};

/// `typical` unless the fuzzer chooses a fraction, or any bits at all — infinities and NaNs among them.
pub fn chooseFloat(smith: *std.testing.Smith, typical: f32) f32 {
    return switch (smith.index(3)) {
        0 => typical,
        1 => @as(f32, @floatFromInt(smith.value(u16))) / 256 - 128,
        else => smith.value(f32),
    };
}

/// A JSON number: `typical` unless the fuzzer chooses a fraction, any finite float's bits, or one past
/// what a float holds — which JSON can say and a float cannot.
pub fn chooseNumber(arena: std.mem.Allocator, smith: *std.testing.Smith, typical: []const u8) std.mem.Allocator.Error![]const u8 {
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

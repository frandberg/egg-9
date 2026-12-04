//! What a glTF 2.0 model needs of the format here: the files beside it that it reaches — its buffers and
//! images named by `uri` — so the build can rebuild a mesh when any of them changes. Reading the model
//! is the baker's (cgltf, `src/tools/asset_baker/mesh/`); this reads the JSON, of a `.gltf` file or of a
//! `.glb` file's first chunk, and nothing else.

const std = @import("std");
const pages = @import("pages.zig");

/// A sanity bound on reading a model file: a `.glb` carries its buffer and perhaps its images, so it
/// may be far past `max_source_bytes`. The build reads one under it at configure time and the baker
/// when it bakes.
pub const max_model_bytes = 1 << 30;

/// What `findExternalFiles` refuses: a file that is no glTF, and one reaching a file not beside it.
pub const FindError = std.mem.Allocator.Error || error{ GltfFileUnrecognized, GltfFileNotBeside };

/// Every file `bytes`, a `.gltf` or `.glb` file, names by a `uri` — each buffer and image not embedded —
/// relative to its directory, percent-decoded, in the order the file names them; each once. All in
/// `arena`.
pub fn findExternalFiles(arena: std.mem.Allocator, bytes: []const u8) FindError![]const []const u8 {
    const json = try findJson(bytes);
    const root = std.json.parseFromSliceLeaky(std.json.Value, arena, json, .{}) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => return error.GltfFileUnrecognized,
    };
    if (root != .object or root.object.get("asset") == null) return error.GltfFileUnrecognized;
    var found: std.ArrayList([]const u8) = .empty;
    for ([_][]const u8{ "buffers", "images" }) |key| {
        const list = root.object.get(key) orelse continue;
        if (list != .array) return error.GltfFileUnrecognized;
        for (list.array.items) |item| {
            if (item != .object) return error.GltfFileUnrecognized;
            const uri = item.object.get("uri") orelse continue;
            if (uri != .string) return error.GltfFileUnrecognized;
            if (std.mem.startsWith(u8, uri.string, "data:")) continue;
            const path = try decodeUri(arena, uri.string);
            if (!isFileBeside(path)) return error.GltfFileNotBeside;
            for (found.items) |already| {
                if (std.mem.eql(u8, already, path)) break;
            } else try found.append(arena, path);
        }
    }
    return found.items;
}

/// Whether a file a model names, decoded, sits beside it: a name, not absolute, with no `..` and no
/// scheme (`https://`). What the build reads and the baker opens are joined onto the model's directory.
pub fn isFileBeside(path: []const u8) bool {
    return path.len > 0 and pages.isBeside(path) and std.mem.indexOf(u8, path, "://") == null;
}

/// The JSON of a `.gltf` file — the file — or of a `.glb` file: its first chunk, by the binary
/// container's header.
fn findJson(bytes: []const u8) error{GltfFileUnrecognized}![]const u8 {
    if (bytes.len < 4 or !std.mem.eql(u8, bytes[0..4], "glTF")) return bytes;
    // Header: magic, version, length; then the chunk's length and type, `JSON`.
    if (bytes.len < 20) return error.GltfFileUnrecognized;
    if (std.mem.readInt(u32, bytes[4..8], .little) != 2) return error.GltfFileUnrecognized;
    const length = std.mem.readInt(u32, bytes[12..16], .little);
    if (!std.mem.eql(u8, bytes[16..20], "JSON") or length > bytes.len - 20) return error.GltfFileUnrecognized;
    return bytes[20..][0..length];
}

/// A URI's path with its percent-escapes decoded — `my%20texture.png` is `my texture.png` — in
/// `arena`. A `%` not followed by two hex digits stays as it is, as cgltf decodes a buffer's path.
pub fn decodeUri(arena: std.mem.Allocator, uri: []const u8) std.mem.Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var at: usize = 0;
    while (at < uri.len) {
        if (uri[at] == '%' and at + 2 < uri.len) {
            const high = std.fmt.charToDigit(uri[at + 1], 16) catch null;
            const low = std.fmt.charToDigit(uri[at + 2], 16) catch null;
            if (high != null and low != null) {
                try out.append(arena, high.? * 16 + low.?);
                at += 3;
                continue;
            }
        }
        try out.append(arena, uri[at]);
        at += 1;
    }
    return out.items;
}

test "a glTF's buffers and images not embedded are found, decoded, each once" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const model =
        \\{"asset":{"version":"2.0"},
        \\ "buffers":[{"uri":"crate.bin","byteLength":4},{"uri":"data:application/octet-stream;base64,AAAA","byteLength":3}],
        \\ "images":[{"uri":"crate%20color.png"},{"bufferView":0,"mimeType":"image/png"},{"uri":"crate.bin"}]}
    ;
    const found = try findExternalFiles(arena.allocator(), model);
    try std.testing.expectEqual(@as(usize, 2), found.len);
    try std.testing.expectEqualStrings("crate.bin", found[0]);
    try std.testing.expectEqualStrings("crate color.png", found[1]);
}

test "a glb's JSON chunk is read, and its own buffer is no file" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const json = "{\"asset\":{\"version\":\"2.0\"},\"buffers\":[{\"byteLength\":4}],\"images\":[{\"uri\":\"t.png\"}]}";
    var glb: [20 + json.len]u8 = undefined;
    @memcpy(glb[0..4], "glTF");
    std.mem.writeInt(u32, glb[4..8], 2, .little);
    std.mem.writeInt(u32, glb[8..12], glb.len, .little);
    std.mem.writeInt(u32, glb[12..16], json.len, .little);
    @memcpy(glb[16..20], "JSON");
    @memcpy(glb[20..], json);
    const found = try findExternalFiles(arena.allocator(), &glb);
    try std.testing.expectEqual(@as(usize, 1), found.len);
    try std.testing.expectEqualStrings("t.png", found[0]);
}

test "a URI decodes only a percent and two hex digits" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectEqualStrings("a b%+1%4", try decodeUri(arena.allocator(), "a%20b%+1%4"));
    try std.testing.expectEqualStrings("\xff", try decodeUri(arena.allocator(), "%fF"));
}

test "a file that is no glTF, or reaches outside its directory, is refused by name" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.GltfFileUnrecognized, findExternalFiles(arena.allocator(), "not json"));
    try std.testing.expectError(error.GltfFileUnrecognized, findExternalFiles(arena.allocator(), "{\"buffers\":[]}"));
    try std.testing.expectError(error.GltfFileNotBeside, findExternalFiles(arena.allocator(), "{\"asset\":{},\"images\":[{\"uri\":\"../secret.png\"}]}"));
    try std.testing.expectError(error.GltfFileNotBeside, findExternalFiles(arena.allocator(), "{\"asset\":{},\"buffers\":[{\"uri\":\"/etc/passwd\"}]}"));
    try std.testing.expectError(error.GltfFileNotBeside, findExternalFiles(arena.allocator(), "{\"asset\":{},\"images\":[{\"uri\":\"https://example.com/t.png\"}]}"));
    try std.testing.expectError(error.GltfFileUnrecognized, findExternalFiles(arena.allocator(), "glTF\x01\x00\x00\x00"));
}

//! The tilemap format: a grid of cells, each empty or one of a small palette of atlas sprites.
//!
//! ```json
//! {
//!   "format": "egg9.tilemap",
//!   "version": 1,
//!   "atlas": "<atlas uuid>",
//!   "width": 3,
//!   "height": 2,
//!   "palette": [
//!     { "sprite": "ground_top", "solid": true }
//!   ],
//!   "cells": [
//!     1, 1, 0,
//!     1, 1, 1
//!   ]
//! }
//! ```
//!
//! - **Cells are row-major, top row first**, the way the file reads. `0` is empty; `n` is
//!   `palette[n - 1]`.
//! - **The palette names sprites, never atlas indices**, by the same rule as `engine.SpriteRef`: a name
//!   survives the atlas being re-exported in another order, an index silently draws something else.
//!   Names are checked against the atlas when the tilemap is drawn, which needs the atlas loaded; the
//!   build checks everything else.
//! - **`solid` is per palette entry**, because whether a tile blocks is a property of the tile, not of
//!   each cell that uses it.
//! - **The atlas is named inside the file, not in the registry's metadata.** This file is what an
//!   editor's tile brush writes, cells and tileset together, and the registry entry stays as empty as
//!   a scene's. Pure `std` here, so the reference is the uuid's text; `engine.Tilemap` turns it into an
//!   `AtlasHandle`.
//! - **Its own format, not a scene component's inline data**, because a level's ground is hundreds of
//!   cells: inline they would bury every other change in a scene diff, and a tilemap shared by two
//!   scenes would be two copies.
//!
//! `write` produces one grid row per line, so a painted tile is a one-line diff, and a parsed file
//! writes back byte for byte.

const std = @import("std");

pub const format_name = "egg9.tilemap";
pub const format_version = 1;

/// What `registry.json` stores for a tilemap entry: nothing. The tiles and the tileset live in the
/// file, and a field added here later is cheap where one removed breaks every registry.
pub const MetaData = struct {};

pub const Tile = struct {
    /// A sprite name in the tilemap's atlas.
    sprite: []const u8,
    /// Collides. Solid cells are merged into as few rectangles as cover them exactly.
    solid: bool = false,
};

const Tilemap = @This();

/// The tileset's uuid, as text (`AtlasHandle.parse` reads it).
atlas: []const u8,
width: u32,
height: u32,
palette: []const Tile,
/// `width * height` entries, row-major, top row first.
cells: []const u16,

/// The tile at column `x` of row `y` (row 0 at the top), or `null` for an empty cell.
pub fn tile(self: Tilemap, x: u32, y: u32) ?Tile {
    const cell = self.cells[@as(usize, y) * self.width + x];
    return if (cell == 0) null else self.palette[cell - 1];
}

/// Every string is owned by `allocator` — pass an arena. Parsed through `std.json.Value` first, so
/// the envelope is checked by name before the body's types are.
pub fn parse(allocator: std.mem.Allocator, bytes: []const u8) !Tilemap {
    const root = try std.json.parseFromSliceLeaky(std.json.Value, allocator, bytes, .{});
    const object = switch (root) {
        .object => |object| object,
        else => return error.NotATilemapFile,
    };
    const format = object.get("format") orelse return error.NotATilemapFile;
    if (format != .string or !std.mem.eql(u8, format.string, format_name)) return error.NotATilemapFile;
    const version = object.get("version") orelse return error.NotATilemapFile;
    if (version != .integer or version.integer != format_version) return error.UnsupportedTilemapVersion;

    const File = struct {
        atlas: []const u8,
        width: u32,
        height: u32,
        palette: []const Tile,
        cells: []const u16,
    };
    const file = try std.json.parseFromValueLeaky(File, allocator, root, .{ .ignore_unknown_fields = true });
    const result = Tilemap{
        .atlas = file.atlas,
        .width = file.width,
        .height = file.height,
        .palette = file.palette,
        .cells = file.cells,
    };
    try result.validate();
    return result;
}

pub fn validate(self: Tilemap) !void {
    if (!isUuidText(self.atlas)) return error.TilemapAtlasNotUuid;
    if (self.width == 0 or self.height == 0) return error.TilemapEmpty;
    if (self.cells.len != @as(u64, self.width) * self.height) return error.TilemapCellCount;
    if (self.palette.len == 0) return error.TilemapEmptyPalette;
    for (self.palette) |entry| {
        if (entry.sprite.len == 0) return error.TilemapEmptySpriteName;
    }
    for (self.cells) |cell| {
        if (cell > self.palette.len) return error.TilemapPaletteIndex;
    }
}

/// The file, in the shape `parse` reads and with one grid row per line. Does not flush.
pub fn write(self: Tilemap, writer: *std.Io.Writer) !void {
    try writer.print("{{\n  \"format\": \"{s}\",\n  \"version\": {d},\n", .{ format_name, format_version });
    try writer.print("  \"atlas\": \"{s}\",\n  \"width\": {d},\n  \"height\": {d},\n", .{ self.atlas, self.width, self.height });
    try writer.writeAll("  \"palette\": [\n");
    for (self.palette, 0..) |entry, index| {
        try writer.writeAll("    { \"sprite\": ");
        try std.json.Stringify.encodeJsonString(entry.sprite, .{}, writer);
        try writer.print(", \"solid\": {} }}{s}\n", .{ entry.solid, if (index + 1 < self.palette.len) "," else "" });
    }
    try writer.writeAll("  ],\n  \"cells\": [\n");
    for (0..self.height) |y| {
        try writer.writeAll("    ");
        const row = self.cells[y * self.width ..][0..self.width];
        for (row, 0..) |cell, x| {
            const last = y + 1 == self.height and x + 1 == self.width;
            try writer.print("{d}{s}", .{ cell, if (last) "" else if (x + 1 == self.width) "," else ", " });
        }
        try writer.writeAll("\n");
    }
    try writer.writeAll("  ]\n}\n");
}

/// The canonical 8-4-4-4-12 hex form. Here rather than through `utils.Uuid`, which this directory
/// cannot import; a uuid that passes this but is not a valid version-4 one is caught by
/// `AtlasHandle.parse` when the tilemap is used.
fn isUuidText(text: []const u8) bool {
    if (text.len != 36) return false;
    for (text, 0..) |char, index| {
        const dash = index == 8 or index == 13 or index == 18 or index == 23;
        if (dash != (char == '-')) return false;
        if (!dash and !std.ascii.isHex(char)) return false;
    }
    return true;
}

const test_tilemap =
    \\{
    \\  "format": "egg9.tilemap",
    \\  "version": 1,
    \\  "atlas": "23d87d0e-cb5a-4e3e-b8c0-63e03bee5ff8",
    \\  "width": 3,
    \\  "height": 2,
    \\  "palette": [
    \\    { "sprite": "ground_top", "solid": true },
    \\    { "sprite": "flower \"quoted\"", "solid": false }
    \\  ],
    \\  "cells": [
    \\    1, 2, 0,
    \\    0, 1, 1
    \\  ]
    \\}
    \\
;

test "a tilemap parses, reads by cell, and writes back byte for byte" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const map = try parse(arena_state.allocator(), test_tilemap);

    try std.testing.expectEqual(@as(u32, 3), map.width);
    // Row 0 is the top row: the file's first line.
    try std.testing.expectEqualStrings("ground_top", map.tile(0, 0).?.sprite);
    try std.testing.expectEqualStrings("flower \"quoted\"", map.tile(1, 0).?.sprite);
    try std.testing.expectEqual(null, map.tile(2, 0));
    try std.testing.expectEqual(null, map.tile(0, 1));
    try std.testing.expect(map.tile(2, 1).?.solid);

    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try map.write(&out.writer);
    try std.testing.expectEqualStrings(test_tilemap, out.written());
}

fn expectRejected(expected: anyerror, bytes: []const u8) !void {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    try std.testing.expectError(expected, parse(arena_state.allocator(), bytes));
}

test "a malformed tilemap is rejected by name" {
    const atlas = "\"atlas\":\"23d87d0e-cb5a-4e3e-b8c0-63e03bee5ff8\"";
    const palette = "\"palette\":[{\"sprite\":\"a\"}]";
    try expectRejected(error.NotATilemapFile, "[]");
    try expectRejected(error.NotATilemapFile, "{\"format\":\"egg9.scene\",\"version\":1}");
    try expectRejected(error.UnsupportedTilemapVersion, "{\"format\":\"egg9.tilemap\",\"version\":2}");
    try expectRejected(error.TilemapAtlasNotUuid, "{\"format\":\"egg9.tilemap\",\"version\":1,\"atlas\":\"platformer\",\"width\":1,\"height\":1," ++ palette ++ ",\"cells\":[1]}");
    try expectRejected(error.TilemapEmpty, "{\"format\":\"egg9.tilemap\",\"version\":1," ++ atlas ++ ",\"width\":0,\"height\":1," ++ palette ++ ",\"cells\":[]}");
    try expectRejected(error.TilemapCellCount, "{\"format\":\"egg9.tilemap\",\"version\":1," ++ atlas ++ ",\"width\":2,\"height\":1," ++ palette ++ ",\"cells\":[1]}");
    try expectRejected(error.TilemapEmptyPalette, "{\"format\":\"egg9.tilemap\",\"version\":1," ++ atlas ++ ",\"width\":1,\"height\":1,\"palette\":[],\"cells\":[0]}");
    try expectRejected(error.TilemapEmptySpriteName, "{\"format\":\"egg9.tilemap\",\"version\":1," ++ atlas ++ ",\"width\":1,\"height\":1,\"palette\":[{\"sprite\":\"\"}],\"cells\":[1]}");
    // One past the palette: index n names palette[n - 1], so 2 is out of range for one entry.
    try expectRejected(error.TilemapPaletteIndex, "{\"format\":\"egg9.tilemap\",\"version\":1," ++ atlas ++ ",\"width\":1,\"height\":1," ++ palette ++ ",\"cells\":[2]}");
    try expectRejected(error.Overflow, "{\"format\":\"egg9.tilemap\",\"version\":1," ++ atlas ++ ",\"width\":1,\"height\":1," ++ palette ++ ",\"cells\":[-1]}");
}

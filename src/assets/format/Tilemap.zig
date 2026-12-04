//! The tilemap format: a grid of cells, each empty or one of a small palette of atlas sprites.
//!
//! ```json
//! {
//!   "format": "egg9.tilemap",
//!   "version": 1,
//!   "atlas": "<atlas uuid>",
//!   "width": 3,
//!   "height": 2,
//!   "cell_size": 1,
//!   "palette": [
//!     { "sprite": "ground", "solid": true, "one_way": false, "inset": { "left": 0, "right": 0, "top": 0, "bottom": 0 } }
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
//! - **The palette names sprites, never atlas indices**, by the same rule as `engine.renderer2d.sprite.SpriteRef`: a name
//!   survives the atlas being re-exported in another order, where an index silently draws something
//!   else. Names are checked against the atlas when the tilemap is drawn, which needs the atlas loaded;
//!   the build checks everything else.
//! - **`solid`, `one_way` and `inset` are per palette entry**: how a tile collides is a property of the
//!   tile, not of each cell that uses it. `inset` moves the collider's edges in from the cell's, in
//!   cells — a plank is the top few pixels of its cell; `one_way` lets things pass up through it. Both
//!   mean nothing without `solid`, and a non-solid entry that sets them is rejected rather than
//!   silently ignored.
//! - **`cell_size` is a cell's side in world units, before the placing entity's scale**, and the map's:
//!   drawing it and colliding with it both need it. Absent, it is 1.
//! - **The atlas is named inside the file**, as the uuid's text; drawing the map
//!   (`renderer2d.tilemap.buildQuads`) turns it into an `AtlasHandle`.
//!
//! `write` produces one grid row per line, so a painted tile is a one-line diff, and a parsed file
//! writes back byte for byte. Why the format is shaped so is in `src/assets/CLAUDE.md`.

const std = @import("std");
const envelope = @import("envelope.zig");
const isUuidText = @import("uuid_text.zig").isUuidText;

pub const format_name = "egg9.tilemap";
pub const format_version = 1;

/// What `registry.json` stores for a tilemap entry: nothing. The tiles and the tileset live in the
/// file.
pub const MetaData = struct {};

pub const Tile = struct {
    /// A sprite name in the tilemap's atlas.
    sprite: []const u8,
    /// Collides. Solid cells are merged into as few rectangles as cover them exactly.
    solid: bool = false,
    /// Blocks only what arrives from above, like a one-way physics body: a platform to jump up through.
    one_way: bool = false,
    /// How far the collider's edges sit inside the cell's, in cells. All zero is the whole cell.
    inset: Inset = .{},

    /// Whether two tiles collide alike — the same collider in their cells — so neighboring cells of
    /// the two may share one body.
    pub fn collidesLike(self: Tile, other: Tile) bool {
        return self.solid == other.solid and self.one_way == other.one_way and std.meta.eql(self.inset, other.inset);
    }
};

/// A collider's edges in from its cell's, in cells: `.{ .bottom = 0.625 }` keeps the top three eighths.
pub const Inset = struct {
    left: f32 = 0,
    right: f32 = 0,
    top: f32 = 0,
    bottom: f32 = 0,

    pub fn isZero(self: Inset) bool {
        return self.left == 0 and self.right == 0 and self.top == 0 and self.bottom == 0;
    }
};

const Tilemap = @This();

/// The tileset's uuid, as text (`AtlasHandle.parse` reads it).
atlas: []const u8,
width: u32,
height: u32,
/// A cell's side in world units, before the placing entity's scale. Positive and finite.
cell_size: f32 = 1,
palette: []const Tile,
/// `width * height` entries, row-major, top row first: `0` empty, `n` the tile `palette[n - 1]`.
cells: []const u16,

/// The tile at column `x` of row `y` (row 0 at the top), or `null` for an empty cell.
pub fn tile(self: Tilemap, x: u32, y: u32) ?Tile {
    return self.palette[self.findPaletteIndex(x, y) orelse return null];
}

/// Where in `palette` the tile at column `x` of row `y` is, or `null` for an empty cell: for a caller
/// keeping something per palette entry, as a renderer keeps each tile's quad.
pub fn findPaletteIndex(self: Tilemap, x: u32, y: u32) ?usize {
    const cell = self.cells[@as(usize, y) * self.width + x];
    return if (cell == 0) null else cell - 1;
}

/// Every string is owned by `allocator` — pass an arena. Parsed through `std.json.Value` first, so
/// the envelope is checked by name before the body's types are: `error.TilemapFileUnrecognized` for another
/// format, `TilemapVersionUnsupported` for another version, then `validate`'s errors.
/// What `validate` refuses.
pub const ValidateError = error{
    TilemapAtlasNotUuid,
    TilemapEmpty,
    TilemapCellSizeInvalid,
    TilemapCellCountMismatch,
    TilemapEmptyPalette,
    TilemapEmptySpriteName,
    TilemapSpriteNameNotUtf8,
    TilemapCollisionWithoutSolid,
    TilemapInsetInvalid,
    TilemapPaletteIndexOutOfRange,
};

/// What `parse` fails with: the JSON, a file of another format or version, and `ValidateError`.
pub const ParseError = std.json.ParseError(std.json.Scanner) || std.json.ParseFromValueError || error{ TilemapFileUnrecognized, TilemapVersionUnsupported } || ValidateError;

pub fn parse(allocator: std.mem.Allocator, bytes: []const u8) ParseError!Tilemap {
    const root = try std.json.parseFromSliceLeaky(std.json.Value, allocator, bytes, .{});
    _ = envelope.checkEnvelope(root, format_name, format_version) catch |err| return switch (err) {
        error.OtherFormat => error.TilemapFileUnrecognized,
        error.VersionUnsupported => error.TilemapVersionUnsupported,
    };

    const File = struct {
        atlas: []const u8,
        width: u32,
        height: u32,
        cell_size: f32 = 1,
        palette: []const Tile,
        cells: []const u16,
    };
    const file = try std.json.parseFromValueLeaky(File, allocator, root, .{ .ignore_unknown_fields = true });
    const result = Tilemap{
        .atlas = file.atlas,
        .width = file.width,
        .height = file.height,
        .cell_size = file.cell_size,
        .palette = file.palette,
        .cells = file.cells,
    };
    try result.validate();
    return result;
}

/// Refuses a map that is not whole: an atlas that is not a version-4 uuid (`TilemapAtlasNotUuid`), no
/// width or height (`TilemapEmpty`), a cell size not positive and finite (`TilemapCellSizeInvalid`), a
/// cell count that is not `width * height` (`TilemapCellCountMismatch`), an empty palette or sprite name, a
/// sprite name that is not UTF-8 (`TilemapSpriteNameNotUtf8`), a collision field on a tile that is not
/// solid (`TilemapCollisionWithoutSolid`), an inset that is negative, not finite or leaves nothing of
/// the cell (`TilemapInsetInvalid`), and a cell naming no palette entry (`TilemapPaletteIndexOutOfRange`).
pub fn validate(self: Tilemap) ValidateError!void {
    if (!isUuidText(self.atlas)) return error.TilemapAtlasNotUuid;
    if (self.width == 0 or self.height == 0) return error.TilemapEmpty;
    if (!std.math.isFinite(self.cell_size) or self.cell_size <= 0) return error.TilemapCellSizeInvalid;
    if (self.cells.len != @as(u64, self.width) * self.height) return error.TilemapCellCountMismatch;
    if (self.palette.len == 0) return error.TilemapEmptyPalette;
    for (self.palette) |entry| {
        if (entry.sprite.len == 0) return error.TilemapEmptySpriteName;
        // A name is text, matched against an atlas's frame names: JSON cannot hold it otherwise.
        if (!std.unicode.utf8ValidateSlice(entry.sprite)) return error.TilemapSpriteNameNotUtf8;
        if (!entry.solid and (entry.one_way or !entry.inset.isZero())) return error.TilemapCollisionWithoutSolid;
        const inset = entry.inset;
        for ([_]f32{ inset.left, inset.right, inset.top, inset.bottom }) |edge| {
            if (!std.math.isFinite(edge) or edge < 0) return error.TilemapInsetInvalid;
        }
        // Something has to be left of the cell to collide with.
        if (inset.left + inset.right >= 1 or inset.top + inset.bottom >= 1) return error.TilemapInsetInvalid;
    }
    for (self.cells) |cell| {
        if (cell > self.palette.len) return error.TilemapPaletteIndexOutOfRange;
    }
}

/// The file, in the shape `parse` reads and with one grid row per line. Does not flush.
pub fn write(self: Tilemap, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    try writer.print("{{\n  \"format\": \"{s}\",\n  \"version\": {d},\n", .{ format_name, format_version });
    try writer.print("  \"atlas\": \"{s}\",\n  \"width\": {d},\n  \"height\": {d},\n  \"cell_size\": {d},\n", .{ self.atlas, self.width, self.height, self.cell_size });
    try writer.writeAll("  \"palette\": [\n");
    for (self.palette, 0..) |entry, index| {
        try writer.writeAll("    { \"sprite\": ");
        try std.json.Stringify.encodeJsonString(entry.sprite, .{}, writer);
        // Every field, defaults included, as a scene writes its components: the file says everything
        // about a tile, and the line a field lives on never moves.
        try writer.print(", \"solid\": {}, \"one_way\": {}, \"inset\": {{ \"left\": {d}, \"right\": {d}, \"top\": {d}, \"bottom\": {d} }} }}{s}\n", .{
            entry.solid,
            entry.one_way,
            entry.inset.left,
            entry.inset.right,
            entry.inset.top,
            entry.inset.bottom,
            if (index + 1 < self.palette.len) "," else "",
        });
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

/// A copy owning everything it holds — the atlas text, every palette entry's sprite name, the cells —
/// in `allocator`, so it outlives whatever `self` was parsed into. A loaded map is immutable, so this is
/// how one is taken to be changed — a level whose tiles break at run time keeps its own copy.
///
/// Pass an arena, as to `parse`: the copy is several allocations with no `deinit`, and a clone that
/// fails part-way leaves what it had copied in `allocator`.
pub fn clone(self: Tilemap, allocator: std.mem.Allocator) std.mem.Allocator.Error!Tilemap {
    const palette = try allocator.alloc(Tile, self.palette.len);
    for (palette, self.palette) |*copy, entry| {
        copy.* = entry;
        copy.sprite = try allocator.dupe(u8, entry.sprite);
    }
    return .{
        .atlas = try allocator.dupe(u8, self.atlas),
        .width = self.width,
        .height = self.height,
        .cell_size = self.cell_size,
        .palette = palette,
        .cells = try allocator.dupe(u16, self.cells),
    };
}

/// The canonical 8-4-4-4-12 hex form of a version-4 uuid of the RFC 4122 variant — everything
/// `utils.Uuid.parse` checks, here because this directory cannot import it. So a map that validates
/// names its atlas in a form `AtlasHandle.parse` takes, and a bad uuid fails once, at load, rather
/// than at every use.
const test_tilemap =
    \\{
    \\  "format": "egg9.tilemap",
    \\  "version": 1,
    \\  "atlas": "00000000-0000-4000-8000-0000000000a1",
    \\  "width": 3,
    \\  "height": 2,
    \\  "cell_size": 0.5,
    \\  "palette": [
    \\    { "sprite": "ground", "solid": true, "one_way": false, "inset": { "left": 0, "right": 0, "top": 0, "bottom": 0 } },
    \\    { "sprite": "flower \"quoted\"", "solid": false, "one_way": false, "inset": { "left": 0, "right": 0, "top": 0, "bottom": 0 } },
    \\    { "sprite": "plank", "solid": true, "one_way": true, "inset": { "left": 0, "right": 0, "top": 0, "bottom": 0.625 } }
    \\  ],
    \\  "cells": [
    \\    1, 2, 0,
    \\    0, 1, 3
    \\  ]
    \\}
    \\
;

test "a tilemap parses, reads by cell, and writes back byte for byte" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const map = try parse(arena_state.allocator(), test_tilemap);

    try std.testing.expectEqual(@as(u32, 3), map.width);
    try std.testing.expectEqual(@as(f32, 0.5), map.cell_size);
    // Row 0 is the top row: the file's first line.
    try std.testing.expectEqualStrings("ground", map.tile(0, 0).?.sprite);
    try std.testing.expectEqualStrings("flower \"quoted\"", map.tile(1, 0).?.sprite);
    try std.testing.expectEqual(null, map.tile(2, 0));
    try std.testing.expectEqual(null, map.tile(0, 1));
    try std.testing.expectEqual(@as(?usize, 1), map.findPaletteIndex(1, 0));
    try std.testing.expectEqual(null, map.findPaletteIndex(0, 1));
    try std.testing.expect(map.tile(2, 1).?.solid);
    try std.testing.expect(map.tile(2, 1).?.one_way);
    try std.testing.expectEqual(@as(f32, 0.625), map.tile(2, 1).?.inset.bottom);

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

test "a clone shares nothing with what it was copied from" {
    var source_arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    const source = try parse(source_arena.allocator(), test_tilemap);
    var copy_arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer copy_arena.deinit();
    const copy = try source.clone(copy_arena.allocator());
    // The source freed — the testing allocator overwrites freed memory, so a copy still pointing into
    // it writes garbage.
    source_arena.deinit();

    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try copy.write(&out.writer);
    try std.testing.expectEqualStrings(test_tilemap, out.written());
}

test "a tilemap leaving out one_way, inset and cell_size reads them as whole solid cells, a unit wide" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const map = try parse(arena_state.allocator(),
        \\{"format":"egg9.tilemap","version":1,"atlas":"00000000-0000-4000-8000-0000000000a1","width":1,"height":1,
        \\ "palette":[{"sprite":"ground","solid":true}],"cells":[1]}
    );
    const entry = map.tile(0, 0).?;
    try std.testing.expect(entry.solid and !entry.one_way and entry.inset.isZero());
    try std.testing.expectEqual(@as(f32, 1), map.cell_size);
}

test "a malformed tilemap is rejected by name" {
    const atlas = "\"atlas\":\"00000000-0000-4000-8000-0000000000a1\"";
    const palette = "\"palette\":[{\"sprite\":\"a\"}]";
    try expectRejected(error.TilemapFileUnrecognized, "[]");
    try expectRejected(error.TilemapFileUnrecognized, "{\"format\":\"egg9.scene2d\",\"version\":1}");
    try expectRejected(error.TilemapVersionUnsupported, "{\"format\":\"egg9.tilemap\",\"version\":2}");
    try expectRejected(error.TilemapAtlasNotUuid, "{\"format\":\"egg9.tilemap\",\"version\":1,\"atlas\":\"tiles\",\"width\":1,\"height\":1," ++ palette ++ ",\"cells\":[1]}");
    // Well-formed hex, but version 1, then the wrong variant: what `Uuid.parse` refuses.
    try expectRejected(error.TilemapAtlasNotUuid, "{\"format\":\"egg9.tilemap\",\"version\":1,\"atlas\":\"00000000-0000-1000-8000-0000000000a1\",\"width\":1,\"height\":1," ++ palette ++ ",\"cells\":[1]}");
    try expectRejected(error.TilemapAtlasNotUuid, "{\"format\":\"egg9.tilemap\",\"version\":1,\"atlas\":\"00000000-0000-4000-7000-0000000000a1\",\"width\":1,\"height\":1," ++ palette ++ ",\"cells\":[1]}");
    try expectRejected(error.TilemapEmpty, "{\"format\":\"egg9.tilemap\",\"version\":1," ++ atlas ++ ",\"width\":0,\"height\":1," ++ palette ++ ",\"cells\":[]}");
    // Every cell would land on one point, or the grid would turn inside out.
    try expectRejected(error.TilemapCellSizeInvalid, "{\"format\":\"egg9.tilemap\",\"version\":1," ++ atlas ++ ",\"width\":1,\"height\":1,\"cell_size\":0," ++ palette ++ ",\"cells\":[1]}");
    try expectRejected(error.TilemapCellSizeInvalid, "{\"format\":\"egg9.tilemap\",\"version\":1," ++ atlas ++ ",\"width\":1,\"height\":1,\"cell_size\":-2," ++ palette ++ ",\"cells\":[1]}");
    try expectRejected(error.TilemapCellCountMismatch, "{\"format\":\"egg9.tilemap\",\"version\":1," ++ atlas ++ ",\"width\":2,\"height\":1," ++ palette ++ ",\"cells\":[1]}");
    try expectRejected(error.TilemapEmptyPalette, "{\"format\":\"egg9.tilemap\",\"version\":1," ++ atlas ++ ",\"width\":1,\"height\":1,\"palette\":[],\"cells\":[0]}");
    try expectRejected(error.TilemapEmptySpriteName, "{\"format\":\"egg9.tilemap\",\"version\":1," ++ atlas ++ ",\"width\":1,\"height\":1,\"palette\":[{\"sprite\":\"\"}],\"cells\":[1]}");
    // One-way and an inset describe a collider, so a tile without one cannot have them.
    try expectRejected(error.TilemapCollisionWithoutSolid, "{\"format\":\"egg9.tilemap\",\"version\":1," ++ atlas ++ ",\"width\":1,\"height\":1,\"palette\":[{\"sprite\":\"a\",\"one_way\":true}],\"cells\":[1]}");
    // Insets that meet leave nothing to collide with.
    try expectRejected(error.TilemapInsetInvalid, "{\"format\":\"egg9.tilemap\",\"version\":1," ++ atlas ++ ",\"width\":1,\"height\":1,\"palette\":[{\"sprite\":\"a\",\"solid\":true,\"inset\":{\"top\":0.5,\"bottom\":0.5}}],\"cells\":[1]}");
    // One past the palette: index n names palette[n - 1], so 2 is out of range for one entry.
    try expectRejected(error.TilemapPaletteIndexOutOfRange, "{\"format\":\"egg9.tilemap\",\"version\":1," ++ atlas ++ ",\"width\":1,\"height\":1," ++ palette ++ ",\"cells\":[2]}");
    try expectRejected(error.Overflow, "{\"format\":\"egg9.tilemap\",\"version\":1," ++ atlas ++ ",\"width\":1,\"height\":1," ++ palette ++ ",\"cells\":[-1]}");
}

test "a sprite name that is not UTF-8 is refused, so no map that validates writes a file parse refuses" {
    const map: Tilemap = .{
        .atlas = "00000000-0000-4000-8000-0000000000a1",
        .width = 1,
        .height = 1,
        .palette = &.{.{ .sprite = "gr\xffund" }},
        .cells = &.{1},
    };
    try std.testing.expectError(error.TilemapSpriteNameNotUtf8, map.validate());
}

test "any map the format accepts writes and reads back the same, to the byte" {
    // A field written in a form that reads back otherwise — a float printed inexactly, a name that
    // does not survive JSON — or a file `parse` refuses although `validate` accepted the map fails
    // here. The corpus's empty input is a one-cell map of one tile, every value its typical one.
    try std.testing.fuzz({}, roundTripMap, .{ .corpus = &.{""} });
}

fn roundTripMap(_: void, smith: *std.testing.Smith) anyerror!void {
    var names: [4][16]u8 = undefined;
    var palette: [4]Tile = undefined;
    const palette_len = smith.valueRangeAtMost(u8, 1, palette.len);
    for (palette[0..palette_len], names[0..palette_len]) |*entry, *name| entry.* = .{
        .sprite = if (smith.value(bool)) name[0..smith.slice(name)] else "ground",
        .solid = smith.value(bool),
        .one_way = smith.value(bool),
        .inset = .{
            .left = chooseFloat(smith, 0),
            .right = chooseFloat(smith, 0),
            .top = chooseFloat(smith, 0),
            .bottom = chooseFloat(smith, 0),
        },
    };
    var cells: [64]u16 = undefined;
    const width = smith.valueRangeAtMost(u32, 1, 8);
    const height = smith.valueRangeAtMost(u32, 1, 8);
    for (cells[0 .. width * height]) |*cell| cell.* = smith.valueRangeAtMost(u16, 0, palette_len);
    const map: Tilemap = .{
        .atlas = "00000000-0000-4000-8000-0000000000a1",
        .width = width,
        .height = height,
        .cell_size = chooseFloat(smith, 1),
        .palette = palette[0..palette_len],
        .cells = cells[0 .. width * height],
    };
    // Only what the format accepts has to survive it.
    map.validate() catch return;

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var written: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer written.deinit();
    try map.write(&written.writer);
    const read = try parse(arena_state.allocator(), written.written());

    try std.testing.expectEqualStrings(map.atlas, read.atlas);
    try std.testing.expectEqual(map.width, read.width);
    try std.testing.expectEqual(map.height, read.height);
    try expectSameBits(map.cell_size, read.cell_size);
    try std.testing.expectEqual(map.palette.len, read.palette.len);
    for (map.palette, read.palette) |entry, back| {
        try std.testing.expectEqualStrings(entry.sprite, back.sprite);
        try std.testing.expectEqual(entry.solid, back.solid);
        try std.testing.expectEqual(entry.one_way, back.one_way);
        inline for (@typeInfo(Inset).@"struct".field_names) |edge| try expectSameBits(@field(entry.inset, edge), @field(back.inset, edge));
    }
    try std.testing.expectEqualSlices(u16, map.cells, read.cells);

    var again: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer again.deinit();
    try read.write(&again.writer);
    try std.testing.expectEqualStrings(written.written(), again.written());
}

/// `typical` unless the fuzzer chooses a fraction of a cell, or any bits at all.
fn chooseFloat(smith: *std.testing.Smith, typical: f32) f32 {
    return switch (smith.index(3)) {
        0 => typical,
        1 => @as(f32, @floatFromInt(smith.value(u16))) / 65536,
        else => smith.value(f32),
    };
}

fn expectSameBits(expected: f32, actual: f32) !void {
    try std.testing.expectEqual(@as(u32, @bitCast(expected)), @as(u32, @bitCast(actual)));
}

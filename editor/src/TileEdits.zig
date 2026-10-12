//! The tilemaps the editor draws and paints, each read from its **source** file — and the brush.
//!
//! **Seeded from the source, not the loaded artifact.** The artifact is whatever the last build made;
//! the source may have changed since. Painting on the artifact and saving would write that stale copy
//! plus the edits over the newer source. So the first time the editor loads a map it reads the source,
//! and hands that to the asset manager (`Assets.replaceTilemap`) — what the viewport shows, what the
//! brush paints, what Play runs and what Save writes are then the same cells.
//!
//! **This store is plain data, with no asset manager in it**: the editor pushes a changed map across
//! (`stale`) after a stroke, an undo or a revert, so the parts that decide what changed are testable
//! with no runtime.

const std = @import("std");
const engine = @import("egg-9");

const Tilemap = engine.asset.tilemap;
const Handle = engine.asset.TilemapHandle;

const TileEdits = @This();

/// One map being edited.
pub const Map = struct {
    arena: std.heap.ArenaAllocator,
    /// As parsed from its source; its `cells` are `cells` below, which the brush writes.
    parsed: Tilemap,
    cells: []u16,
    /// The cells as last read from or written to the source — what `modified` measures against.
    saved: []u16,
    /// The source file, absolute.
    source_path: []const u8,
    /// Changed since the asset manager last got a copy.
    stale: bool = true,
    /// Bumped by every change, so whatever caches what the map draws knows to rebuild.
    revision: u32 = 0,

    /// The map as it is now, cells included. Borrowed from this store.
    pub fn current(self: *const Map) Tilemap {
        var map = self.parsed;
        map.cells = self.cells;
        return map;
    }

    pub fn modified(self: *const Map) bool {
        return !std.mem.eql(u16, self.cells, self.saved);
    }

    /// Written to the source: this is what is on disk now.
    pub fn markSaved(self: *Map) void {
        @memcpy(self.saved, self.cells);
    }
};

/// How the viewport's left button acts on the primary selection's tilemap.
pub const Brush = struct {
    /// Painting, rather than picking and moving.
    painting: bool = false,
    /// What a left drag paints: `n` for palette entry `n - 1`. A right drag, or Shift, erases.
    tile: u16 = 1,
    /// The cells when the stroke under way began, until the button comes up.
    stroke: ?struct { map: Handle, before: []u16 } = null,
};

allocator: std.mem.Allocator,
/// `null` for a map whose source could not be read: drawn from its artifact, and not paintable.
maps: std.AutoArrayHashMapUnmanaged(Handle, ?*Map) = .empty,

pub fn init(allocator: std.mem.Allocator) TileEdits {
    return .{ .allocator = allocator };
}

pub fn deinit(self: *TileEdits) void {
    for (self.maps.values()) |map| if (map) |held| self.destroy(held);
    self.maps.deinit(self.allocator);
}

/// Start editing `handle` from its source's `bytes`, replacing any edits held for it.
pub fn seed(self: *TileEdits, handle: Handle, source_path: []const u8, bytes: []const u8) !void {
    const map = try self.allocator.create(Map);
    errdefer self.allocator.destroy(map);
    map.* = .{ .arena = .init(self.allocator), .parsed = undefined, .cells = undefined, .saved = undefined, .source_path = undefined };
    errdefer map.arena.deinit();
    const arena = map.arena.allocator();
    map.parsed = try Tilemap.parse(arena, bytes);
    map.cells = try arena.dupe(u16, map.parsed.cells);
    map.saved = try arena.dupe(u16, map.parsed.cells);
    map.source_path = try arena.dupe(u8, source_path);
    const entry = try self.maps.getOrPut(self.allocator, handle);
    if (entry.found_existing) if (entry.value_ptr.*) |old| self.destroy(old);
    entry.value_ptr.* = map;
}

/// Remember that `handle`'s source could not be read, so it is not tried every frame.
pub fn markUnreadable(self: *TileEdits, handle: Handle) !void {
    const entry = try self.maps.getOrPut(self.allocator, handle);
    if (entry.found_existing) if (entry.value_ptr.*) |old| self.destroy(old);
    entry.value_ptr.* = null;
}

/// Whether `handle` has been seeded or tried.
pub fn known(self: *const TileEdits, handle: Handle) bool {
    return self.maps.contains(handle);
}

/// The map being edited, or `null` if it is not — never seeded, or its source unreadable.
pub fn get(self: *const TileEdits, handle: Handle) ?*Map {
    return self.maps.get(handle) orelse null;
}

/// What the map's quads were built from: 0 for one not edited.
pub fn revision(self: *const TileEdits, handle: Handle) u32 {
    const map = self.get(handle) orelse return 0;
    return map.revision;
}

/// Set cell `(x, y)` to `value` — `n` for palette entry `n - 1`, 0 to clear. Whether anything changed;
/// a value the palette has no entry for changes nothing.
pub fn paint(self: *TileEdits, handle: Handle, x: u32, y: u32, value: u16) bool {
    const map = self.get(handle) orelse return false;
    if (x >= map.parsed.width or y >= map.parsed.height or value > map.parsed.palette.len) return false;
    const cell = &map.cells[@as(usize, y) * map.parsed.width + x];
    if (cell.* == value) return false;
    cell.* = value;
    touch(map);
    return true;
}

/// Make the cells exactly `cells` — an undo or a redo of a stroke.
pub fn setCells(self: *TileEdits, handle: Handle, cells: []const u16) void {
    const map = self.get(handle) orelse return;
    if (cells.len != map.cells.len) return;
    @memcpy(map.cells, cells);
    touch(map);
}

fn touch(map: *Map) void {
    map.stale = true;
    map.revision +%= 1;
}

fn destroy(self: *TileEdits, map: *Map) void {
    map.arena.deinit();
    self.allocator.destroy(map);
}

const test_source =
    \\{
    \\  "format": "egg9.tilemap",
    \\  "version": 1,
    \\  "atlas": "23d87d0e-cb5a-4e3e-b8c0-63e03bee5ff8",
    \\  "width": 3,
    \\  "height": 1,
    \\  "palette": [
    \\    { "sprite": "grass", "solid": true, "one_way": false, "inset": { "left": 0, "right": 0, "top": 0, "bottom": 0 } }
    \\  ],
    \\  "cells": [
    \\    1, 0, 1
    \\  ]
    \\}
    \\
;

pub const test_handle: Handle = .fromInt(0x5b1e0c3a_7d2f_4a6b_8c9d_0e1f2a3b4c5d);

/// A store holding `test_source` as `test_handle`, for the history's tests too.
pub fn testEdits() !TileEdits {
    var edits = TileEdits.init(std.testing.allocator);
    errdefer edits.deinit();
    try edits.seed(test_handle, "/nowhere/ground.json", test_source);
    return edits;
}

test "an unpainted map writes back to its source byte for byte" {
    var edits = try testEdits();
    defer edits.deinit();
    const map = edits.get(test_handle).?;
    try std.testing.expect(!map.modified());
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try map.current().write(&out.writer);
    try std.testing.expectEqualStrings(test_source, out.written());
}

test "a painted cell shows in the map and makes it modified, until saved" {
    var edits = try testEdits();
    defer edits.deinit();
    const map = edits.get(test_handle).?;
    map.stale = false;
    try std.testing.expect(edits.paint(test_handle, 1, 0, 1));
    try std.testing.expect(map.current().tile(1, 0) != null);
    try std.testing.expect(map.modified());
    try std.testing.expect(map.stale);
    try std.testing.expectEqual(@as(u32, 1), edits.revision(test_handle));
    // The same value again is no change.
    try std.testing.expect(!edits.paint(test_handle, 1, 0, 1));
    map.markSaved();
    try std.testing.expect(!map.modified());
}

test "a tile the palette lacks, or a cell off the map, paints nothing" {
    var edits = try testEdits();
    defer edits.deinit();
    try std.testing.expect(!edits.paint(test_handle, 1, 0, 2));
    try std.testing.expect(!edits.paint(test_handle, 3, 0, 1));
    try std.testing.expect(!edits.get(test_handle).?.modified());
}

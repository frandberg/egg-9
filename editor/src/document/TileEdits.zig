//! The tilemaps the editor draws and paints, each read from its **source** file — and served, edits
//! included, to whatever the editor hands an `Assets`: its own drawing, and the applet it plays.
//!
//! **Seeded from the source, not the loaded artifact.** The artifact is whatever the last build made;
//! the source may have changed since. Painting on the artifact and saving would write that stale copy
//! plus the edits over the newer source. So the first time the editor draws a map it reads the source,
//! and from then on what the viewport shows, what the brush paints, what Play runs and what Save writes
//! are the same cells.
//!
//! **Served, not pushed** (`assets`). The editor's drawing and the applet it hosts read tilemaps through
//! an `Assets` over the runtime's whose `tilemap` answers from here for every map read from its source,
//! and forwards everything else — loads and unloads included, so the counting is the runtime's as
//! before. It replaced `AssetEdits.replaceTilemap`, which overwrote the loaded asset in the runtime's
//! manager: an interface in `core`, an implementation in the runtime and a sync step here, so that a
//! shared, counted asset could change under every holder. Now loaded assets are immutable, and the
//! host decides what its applet sees, as it already does for input.
//!
//! **Each map has a revision**, bumped by every change — a paint, an undo, a re-read — which is how
//! anything built from its cells (the scene view's tile quads) knows to rebuild, with no notification
//! to forget.

const std = @import("std");
const engine = @import("egg-9");

const Assets = engine.Assets;
const Tilemap = engine.asset.tilemap;
const Handle = engine.asset.TilemapHandle;

const TileEdits = @This();

/// One map being edited. Allocated once and kept where it is for as long as the store holds it — a
/// re-read included — so the `*const Tilemap` that `assets` hands out stays valid, as a loaded asset's
/// does.
pub const Map = struct {
    arena: std.heap.ArenaAllocator,
    /// As parsed from its source, with its `cells` the brush's: the map as it is now.
    parsed: Tilemap,
    cells: []u16,
    /// The cells as last read from or written to the source — what `modified` measures against.
    saved: []u16,
    /// The source file, absolute.
    source_path: []const u8,
    /// Bumped by every change to the cells, and by a re-read: what a cache of anything built from the
    /// map compares.
    revision: u32 = 0,

    /// The map as it is now, cells included. Borrowed from this store.
    pub fn current(self: *const Map) *const Tilemap {
        return &self.parsed;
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
    /// What a left drag paints: `n` for palette entry `n - 1`. A right drag, or Shift, erases. A stroke
    /// under way is the document's (`Document.stroke`): it is a change to the maps, not a setting.
    tile: u16 = 1,
};

allocator: std.mem.Allocator,
/// What `assets` serves everything else from: the runtime's.
inner: Assets,
/// `null` for a map whose source could not be read: drawn from its artifact, and not paintable.
maps: std.AutoArrayHashMapUnmanaged(Handle, ?*Map) = .empty,

pub fn init(allocator: std.mem.Allocator, inner: Assets) TileEdits {
    return .{ .allocator = allocator, .inner = inner };
}

pub fn deinit(self: *TileEdits) void {
    for (self.maps.values()) |map| if (map) |held| self.destroy(held);
    self.maps.deinit(self.allocator);
}

/// Start editing `handle` from its source's `bytes`, replacing any edits held for it — in the same
/// `Map`, so a pointer to its tilemap stays valid. A failure changes nothing.
pub fn seed(self: *TileEdits, handle: Handle, source_path: []const u8, bytes: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(self.allocator);
    errdefer arena.deinit();
    const scratch = arena.allocator();
    var parsed = try Tilemap.parse(scratch, bytes);
    const cells = try scratch.dupe(u16, parsed.cells);
    parsed.cells = cells;
    const saved = try scratch.dupe(u16, cells);
    const path = try scratch.dupe(u8, source_path);

    const entry = try self.maps.getOrPut(self.allocator, handle);
    const existing = if (entry.found_existing) entry.value_ptr.* else null;
    const map = existing orelse self.allocator.create(Map) catch |err| {
        if (!entry.found_existing) _ = self.maps.swapRemove(handle);
        return err;
    };
    const next_revision: u32 = if (existing) |old| old.revision +% 1 else 0;
    if (existing) |old| old.arena.deinit();
    map.* = .{ .arena = arena, .parsed = parsed, .cells = cells, .saved = saved, .source_path = path, .revision = next_revision };
    entry.value_ptr.* = map;
}

/// Remember that `handle`'s source could not be read, so it is not tried every frame. A map already
/// read stays as it is: something may hold a pointer to it.
pub fn markUnreadable(self: *TileEdits, handle: Handle) !void {
    const entry = try self.maps.getOrPut(self.allocator, handle);
    if (!entry.found_existing) entry.value_ptr.* = null;
}

/// `handle`'s revision, or 0 for a map not being edited.
pub fn revision(self: *const TileEdits, handle: Handle) u32 {
    const map = self.get(handle) orelse return 0;
    return map.revision;
}

/// Whether `handle` has been seeded or tried.
pub fn known(self: *const TileEdits, handle: Handle) bool {
    return self.maps.contains(handle);
}

/// The map being edited, or `null` if it is not — never seeded, or its source unreadable.
pub fn get(self: *const TileEdits, handle: Handle) ?*Map {
    return self.maps.get(handle) orelse null;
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
    map.revision +%= 1;
}

/// The runtime's `Assets` with every map read from its source answered from here, edits included.
/// Everything else — loads and unloads too, so counting stays the runtime's — is forwarded to `inner`.
/// A map not loaded through it is `null` as ever: the edits are what a loaded map holds, not a way
/// around loading it.
pub fn assets(self: *TileEdits) Assets {
    return .{ .ctx = self, .vtab = &served };
}

const served: Assets.VTab = blk: {
    var table: Assets.VTab = undefined;
    for (@typeInfo(Assets.VTab).@"struct".field_names) |name| {
        @field(table, name) = if (std.mem.eql(u8, name, "tilemap")) &servedTilemap else forward(name);
    }
    break :blk table;
};

fn servedTilemap(ctx: *anyopaque, handle: Handle) ?*const Tilemap {
    const self: *TileEdits = @ptrCast(@alignCast(ctx));
    const loaded = self.inner.tilemap(handle) orelse return null;
    if (self.get(handle)) |map| return map.current();
    return loaded;
}

/// `VTab.<name>`, passed through to `inner` — every entry takes the context and one handle.
fn forward(comptime name: []const u8) @FieldType(Assets.VTab, name) {
    const info = @typeInfo(@typeInfo(@FieldType(Assets.VTab, name)).pointer.child).@"fn";
    if (info.param_types.len != 2) @compileError("TileEdits.assets: VTab." ++ name ++ " no longer takes (ctx, handle)");
    return &struct {
        fn call(ctx: *anyopaque, handle: info.param_types[1].?) info.return_type.? {
            const self: *TileEdits = @ptrCast(@alignCast(ctx));
            return @field(self.inner.vtab, name)(self.inner.ctx, handle);
        }
    }.call;
}

fn destroy(self: *TileEdits, map: *Map) void {
    map.arena.deinit();
    self.allocator.destroy(map);
}

const test_source =
    \\{
    \\  "format": "egg9.tilemap",
    \\  "version": 1,
    \\  "atlas": "00000000-0000-4000-8000-0000000000a1",
    \\  "width": 3,
    \\  "height": 1,
    \\  "cell_size": 1,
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

/// A store holding `test_source` as `test_handle`, for the history's tests too. Its `inner` is never
/// reached by them.
pub fn testEdits() !TileEdits {
    var edits = TileEdits.init(std.testing.allocator, undefined);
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
    try std.testing.expect(edits.paint(test_handle, 1, 0, 1));
    try std.testing.expect(map.current().tile(1, 0) != null);
    try std.testing.expect(map.modified());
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

test "every change bumps the revision: a paint, a set and a re-read" {
    var edits = try testEdits();
    defer edits.deinit();
    var last = edits.revision(test_handle);
    try std.testing.expect(edits.paint(test_handle, 1, 0, 1));
    try std.testing.expect(edits.revision(test_handle) != last);
    last = edits.revision(test_handle);
    edits.setCells(test_handle, &.{ 0, 0, 0 });
    try std.testing.expect(edits.revision(test_handle) != last);
    last = edits.revision(test_handle);
    try edits.seed(test_handle, "/nowhere/ground.json", test_source);
    try std.testing.expect(edits.revision(test_handle) != last);
}

test "a re-read keeps the map where it was, so a pointer to its tilemap stays valid" {
    var edits = try testEdits();
    defer edits.deinit();
    const before = edits.get(test_handle).?.current();
    _ = edits.paint(test_handle, 1, 0, 1);
    try edits.seed(test_handle, "/nowhere/ground.json", test_source);
    try std.testing.expectEqual(before, edits.get(test_handle).?.current());
    try std.testing.expectEqual(@as(u16, 0), before.cells[1]);
}

/// The runtime's `Assets` as far as a map is concerned: it answers `loaded` for any tilemap while
/// `is_loaded`, and counts loads and unloads. Every other entry is unreachable — the subject is which
/// calls `TileEdits.assets` answers itself and which it passes on, and the rest are the generated
/// forward.
const FakeAssets = struct {
    loaded: Tilemap,
    is_loaded: bool = true,
    loads: u32 = 0,
    unloads: u32 = 0,

    fn assets(self: *FakeAssets) Assets {
        return .{ .ctx = self, .vtab = &vtab };
    }

    const vtab: Assets.VTab = blk: {
        var table: Assets.VTab = undefined;
        for (@typeInfo(Assets.VTab).@"struct".field_names) |name| @field(table, name) = unexpected(name);
        table.tilemap = &tilemap;
        table.loadTilemap = &loadTilemap;
        table.unload = &unload;
        break :blk table;
    };

    fn tilemap(ctx: *anyopaque, _: Handle) ?*const Tilemap {
        const self: *FakeAssets = @ptrCast(@alignCast(ctx));
        return if (self.is_loaded) &self.loaded else null;
    }
    fn loadTilemap(ctx: *anyopaque, _: Handle) anyerror!void {
        const self: *FakeAssets = @ptrCast(@alignCast(ctx));
        self.loads += 1;
    }
    fn unload(ctx: *anyopaque, _: engine.asset.Handle) void {
        const self: *FakeAssets = @ptrCast(@alignCast(ctx));
        self.unloads += 1;
    }
    fn unexpected(comptime name: []const u8) @FieldType(Assets.VTab, name) {
        const info = @typeInfo(@typeInfo(@FieldType(Assets.VTab, name)).pointer.child).@"fn";
        return &struct {
            fn call(_: *anyopaque, _: info.param_types[1].?) info.return_type.? {
                unreachable;
            }
        }.call;
    }
};

test "the served assets answer an edited map from the edits, and pass everything else on" {
    var inner: FakeAssets = .{ .loaded = undefined };
    var edits = try testEdits();
    defer edits.deinit();
    edits.inner = inner.assets();
    const passed = edits.assets();
    const other: Handle = .fromInt(0x00000000_0000_4000_8000_0000000000ee);

    // An edited map is the edits'; one not being edited is the runtime's.
    try std.testing.expectEqual(edits.get(test_handle).?.current(), passed.tilemap(test_handle).?);
    try std.testing.expectEqual(@as(*const Tilemap, &inner.loaded), passed.tilemap(other).?);
    // Not loaded is not loaded, edits or no.
    inner.is_loaded = false;
    try std.testing.expectEqual(@as(?*const Tilemap, null), passed.tilemap(test_handle));
    // Loads and unloads are the runtime's to count.
    try passed.loadTilemap(test_handle);
    passed.unload(.{ .tilemap = test_handle });
    try std.testing.expectEqual(@as(u32, 1), inner.loads);
    try std.testing.expectEqual(@as(u32, 1), inner.unloads);
}

//! The tilemaps the editor draws and paints, each read from its source file, and served, edits
//! included, through `assets` — to the editor's drawing and to the game it plays (`editor/CLAUDE.md`,
//! the tile brush).
//!
//! `seed` reads a map, `paint` and `setCells` change it, and each change bumps the map's `revision`,
//! which anything built from its cells compares.

const std = @import("std");
const builtin = @import("builtin");
const engine = @import("egg-9");
const asset = @import("asset");
const utils = @import("utils");
const assets_overlay = @import("../assets/assets_overlay.zig");
const RegistryIndex = @import("../assets/RegistryIndex.zig");
const Status = @import("../ui/Status.zig");

const Assets = engine.Assets;
const Tilemap = engine.asset.Tilemap;
const Handle = engine.asset.TilemapHandle;

const log = std.log.scoped(.editor);

const TileEdits = @This();

/// One map being edited. Allocated once and kept where it is for as long as the store holds it — a
/// re-read included — so the `*const Tilemap` that `assets` hands out stays valid, as a loaded asset's
/// does.
pub const Map = struct {
    arena: std.heap.ArenaAllocator,
    /// As parsed from its source, with its `cells` the brush's: the map as it is now.
    parsed: Tilemap,
    cells: []u16,
    /// The cells as last read from or written to the source — what `isModified` measures against.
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

    pub fn isModified(self: *const Map) bool {
        return !std.mem.eql(u16, self.cells, self.saved);
    }

    /// Written to the source: this is what is on disk now.
    pub fn markSaved(self: *Map) void {
        @memcpy(self.saved, self.cells);
    }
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
pub fn seed(self: *TileEdits, handle: Handle, source_path: []const u8, bytes: []const u8) Tilemap.ParseError!void {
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

/// Start editing `handle` from its source, which `registry_index` names (`seed`): a map the registry
/// lacks is `error.AssetUnregistered`, and a source that cannot be read or parsed its own error.
pub fn readSource(self: *TileEdits, io: std.Io, registry_index: *const RegistryIndex, handle: Handle) (std.Io.Dir.ReadFileAllocError || Tilemap.ParseError || error{AssetUnregistered})!void {
    const entry = RegistryIndex.find(RegistryIndex.Tilemap, registry_index.tilemaps, handle) orelse return error.AssetUnregistered;
    const path = try registry_index.makeSourcePath(self.allocator, entry.source_path);
    defer self.allocator.free(path);
    const bytes = try std.Io.Dir.cwd().readFileAlloc(io, path, self.allocator, .limited(asset.max_source_bytes));
    defer self.allocator.free(bytes);
    try self.seed(handle, path, bytes);
}

/// `readSource`, and a map whose source cannot be read drawn from its artifact and not paintable, with
/// a warning saying why (`markUnreadable`); out of memory, it is read next time.
pub fn seedSource(self: *TileEdits, io: std.Io, registry_index: *const RegistryIndex, handle: Handle) std.mem.Allocator.Error!void {
    self.readSource(io, registry_index, handle) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => {
            log.warn("tilemap {f}: cannot read its source ({t}); it is drawn as built and cannot be painted", .{ handle, err });
            try self.markUnreadable(handle);
        },
    };
}

/// Every map painted since it was read or saved, written to its source, which the next build turns into
/// the artifact the game ships. How many were; `null` when one could not be, the reason in `status`.
pub fn saveModified(self: *TileEdits, io: std.Io, status: *Status) std.mem.Allocator.Error!?usize {
    var saved: usize = 0;
    for (self.maps.values()) |held| {
        const map = held orelse continue;
        if (!map.isModified()) continue;
        var out: std.Io.Writer.Allocating = .init(self.allocator);
        defer out.deinit();
        // Written into memory: a write that fails is out of memory.
        map.current().write(&out.writer) catch return error.OutOfMemory;
        utils.file.writeAtomically(io, map.source_path, out.written()) catch |err| {
            status.set("save failed: {s}: {t}", .{ map.source_path, err });
            return null;
        };
        map.markSaved();
        saved += 1;
    }
    return saved;
}

/// Remember that `handle`'s source could not be read, so it is not tried every frame. A map already
/// read stays as it is: something may hold a pointer to it.
pub fn markUnreadable(self: *TileEdits, handle: Handle) std.mem.Allocator.Error!void {
    const entry = try self.maps.getOrPut(self.allocator, handle);
    if (!entry.found_existing) entry.value_ptr.* = null;
}

/// `handle`'s revision, or 0 for a map not being edited.
pub fn revision(self: *const TileEdits, handle: Handle) u32 {
    const map = self.get(handle) orelse return 0;
    return map.revision;
}

/// Whether `handle` has been seeded or tried.
pub fn isKnown(self: *const TileEdits, handle: Handle) bool {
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

const served = assets_overlay.vtable(TileEdits, "inner", Answers);

/// The entries the overlay answers itself (`assets_overlay`): only `tilemap`.
const Answers = struct {
    pub fn tilemap(ctx: *anyopaque, handle: Handle) ?*const Tilemap {
        const self: *TileEdits = @ptrCast(@alignCast(ctx));
        const loaded = self.inner.tilemap(handle) orelse return null;
        if (self.get(handle)) |map| return map.current();
        return loaded;
    }
};

fn destroy(self: *TileEdits, map: *Map) void {
    map.arena.deinit();
    self.allocator.destroy(map);
}

/// A map of three cells, `1, 0, 1`, for the tests of what holds tile edits: this store's, the
/// history's and the document's.
pub const testing = if (builtin.is_test) struct {
    pub const source = test_source;
    pub const handle = test_handle;

    /// A store holding `source` as `handle`. Its `inner` is never reached by a map's own calls.
    pub fn edits(allocator: std.mem.Allocator) !TileEdits {
        var held = TileEdits.init(allocator, undefined);
        errdefer held.deinit();
        try held.seed(handle, "/nowhere/ground.json", source);
        return held;
    }
} else @compileError("TileEdits.testing is for test builds");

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

const test_handle: Handle = .fromInt(0x5b1e0c3a_7d2f_4a6b_8c9d_0e1f2a3b4c5d);

fn testEdits() !TileEdits {
    return testing.edits(std.testing.allocator);
}

test "an unpainted map writes back to its source byte for byte" {
    var edits = try testEdits();
    defer edits.deinit();
    const map = edits.get(test_handle).?;
    try std.testing.expect(!map.isModified());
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
    try std.testing.expect(map.isModified());
    // The same value again is no change.
    try std.testing.expect(!edits.paint(test_handle, 1, 0, 1));
    map.markSaved();
    try std.testing.expect(!map.isModified());
}

test "a tile the palette lacks, or a cell off the map, paints nothing" {
    var edits = try testEdits();
    defer edits.deinit();
    try std.testing.expect(!edits.paint(test_handle, 1, 0, 2));
    try std.testing.expect(!edits.paint(test_handle, 3, 0, 1));
    try std.testing.expect(!edits.get(test_handle).?.isModified());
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

    const vtab = assets_overlay.fake(struct {
        pub const tilemap = FakeAssets.tilemap;
        pub const loadTilemap = FakeAssets.loadTilemap;
        pub const unload = FakeAssets.unload;
    });

    fn tilemap(ctx: *anyopaque, _: Handle) ?*const Tilemap {
        const self: *FakeAssets = @ptrCast(@alignCast(ctx));
        return if (self.is_loaded) &self.loaded else null;
    }
    fn loadTilemap(ctx: *anyopaque, _: Handle) !void {
        const self: *FakeAssets = @ptrCast(@alignCast(ctx));
        self.loads += 1;
    }
    fn unload(ctx: *anyopaque, _: engine.asset.Handle) void {
        const self: *FakeAssets = @ptrCast(@alignCast(ctx));
        self.unloads += 1;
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

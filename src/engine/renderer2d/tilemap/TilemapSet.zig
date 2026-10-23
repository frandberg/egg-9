//! Tilemaps kept and drawn: each a map's tiles at a placement, reached by a handle the app keeps with
//! its entity. A map's quads are built once, when it is added or moved, and handed to a renderer each
//! frame. Tiles are the world's, never the screen layer's.

const std = @import("std");
const asset = @import("asset");
const utils = @import("utils");

const Renderer2D = @import("../Renderer2D.zig");
const AssetSet = @import("../../assets/AssetSet.zig");
const WorldTransform = @import("../../entities/entities.zig").WorldTransform;
const Tilemap = @import("Tilemap.zig");
const tile_quads = @import("quads.zig");

const TilemapSet = @This();

/// A tilemap's identity in a `TilemapSet`.
pub const Handle = utils.SlotHandle(.tilemap);

pub const Entry = struct {
    tilemap: Tilemap,
    transform: WorldTransform,
    /// Its tiles where it is, one per filled cell (`tilemap.buildQuads`).
    quads: []Renderer2D.Quad,
};

allocator: std.mem.Allocator,
entries: utils.SlotMap(.tilemap, Entry),

pub fn init(allocator: std.mem.Allocator) TilemapSet {
    return .{ .allocator = allocator, .entries = .init(allocator) };
}

pub fn deinit(self: *TilemapSet) void {
    var it = self.entries.iterator();
    while (it.next()) |entry| self.allocator.free(entry.value.quads);
    self.entries.deinit();
}

/// `tilemap` added at `transform`, its map and the atlases its palette names loaded into `assets` if
/// they were not. Errors as `tilemap.buildQuads`'s.
pub fn add(self: *TilemapSet, assets: *AssetSet, tilemap: Tilemap, transform: WorldTransform) !Handle {
    const built = try self.build(assets, tilemap, transform);
    errdefer self.allocator.free(built);
    return self.entries.create(.{ .tilemap = tilemap, .transform = transform, .quads = built });
}

/// A stale handle is logged and ignored: this is a cleanup path.
pub fn remove(self: *TilemapSet, handle: Handle) void {
    const entry = self.entries.take(handle) catch |err| {
        std.log.scoped(.engine).err("remove of tilemap {f}: {t}", .{ handle, err });
        return;
    };
    self.allocator.free(entry.quads);
}

/// The tilemap `handle` names, or `null` once it is removed.
pub fn get(self: *const TilemapSet, handle: Handle) ?*const Entry {
    return self.entries.get(handle);
}

/// The tilemap moved, turned or scaled to `transform`, its tiles built again where it now is. Nothing
/// for a removed one; on an error the map stays where it was.
pub fn setTransform(self: *TilemapSet, assets: *AssetSet, handle: Handle, transform: WorldTransform) !void {
    const entry = self.entries.get(handle) orelse return;
    const built = try self.build(assets, entry.tilemap, transform);
    self.allocator.free(entry.quads);
    entry.quads = built;
    entry.transform = transform;
}

/// Every map's tiles handed to `renderer` for its next frame, in the order the maps were added.
pub fn draw(self: *const TilemapSet, renderer: *Renderer2D) !void {
    var it = self.entries.constIterator();
    while (it.next()) |entry| for (entry.value.quads) |quad| try renderer.draw(quad);
}

fn build(self: *const TilemapSet, assets: *AssetSet, tilemap: Tilemap, transform: WorldTransform) ![]Renderer2D.Quad {
    const map = try assets.loadTilemap(tilemap.map);
    return tile_quads.buildQuads(self.allocator, assets, map, transform.grid(map.cell_size));
}

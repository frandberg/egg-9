//! The renderer's tilemaps: each a map's tiles placed by its entity, in a group, reached by a handle
//! (`Renderer2D.addTilemap`). Its tiles are built once, in the map's own frame, when it is added, and
//! placed when it moves, so a frame only copies them. Tiles are the world's, never the screen layer's.

const std = @import("std");
const math = @import("math");
const utils = @import("utils");

const Renderer2D = @import("../Renderer2D.zig");
const SpritePass = @import("../SpritePass.zig");
const AssetSet = @import("../../assets/AssetSet.zig");
const Tilemap = @import("Tilemap.zig");
const tile_quads = @import("quads.zig");

const TilemapSet = @This();

/// A tilemap's identity in the renderer.
pub const Handle = utils.SlotHandle(.tilemap);

const Entry = struct {
    group: Renderer2D.Group,
    visible: bool = true,
    /// Where its entity is, as it was handed over.
    placement: math.Mat4f,
    /// Its tiles in the map's own frame, one per filled cell (`tilemap.buildQuads`).
    local: []SpritePass.Placed,
    /// `local` placed by `placement`, one for one.
    placed: []SpritePass.Placed,
};

allocator: std.mem.Allocator,
entries: utils.SlotMap(.tilemap, Entry),

pub fn init(allocator: std.mem.Allocator) TilemapSet {
    return .{ .allocator = allocator, .entries = .init(allocator) };
}

pub fn deinit(self: *TilemapSet) void {
    var it = self.entries.iterator();
    while (it.next()) |entry| self.free(entry.value);
    self.entries.deinit();
}

/// `tilemap` added to `group` at `placement`, its map and the atlases its palette names loaded into
/// `assets` if they were not. Errors as `tilemap.buildQuads`'s.
/// What `add` fails with: building the map's quads (`BuildError`).
pub const AddError = tile_quads.BuildError;

pub fn add(self: *TilemapSet, assets: *AssetSet, group: Renderer2D.Group, tilemap: Tilemap, placement: math.Mat4f) AddError!Handle {
    const map = try assets.loadTilemap(tilemap.map);
    const built = try tile_quads.buildQuads(self.allocator, assets, map, .{ .placement = .identity, .pitch = map.cell_size });
    defer self.allocator.free(built);
    const local = try self.allocator.alloc(SpritePass.Placed, built.len);
    errdefer self.allocator.free(local);
    const placed = try self.allocator.alloc(SpritePass.Placed, built.len);
    errdefer self.allocator.free(placed);
    for (local, built) |*kept, quad| kept.* = .fromQuad(quad);
    var entry: Entry = .{ .group = group, .placement = placement, .local = local, .placed = placed };
    place(&entry);
    return self.entries.create(entry);
}

/// A stale handle is logged and ignored: this is a cleanup path.
pub fn remove(self: *TilemapSet, handle: Handle) void {
    const entry = self.entries.take(handle) catch |err| {
        std.log.scoped(.engine).err("remove of tilemap {f}: {t}", .{ handle, err });
        return;
    };
    self.free(&entry);
}

/// Every tilemap of `group` removed.
pub fn removeGroup(self: *TilemapSet, group: Renderer2D.Group) void {
    var it = self.entries.iterator();
    while (it.next()) |entry| if (entry.value.group.eql(group)) self.remove(entry.handle);
}

/// Where the tilemap is, as last handed over; `null` once it is removed.
pub fn transform(self: *const TilemapSet, handle: Handle) ?math.Mat4f {
    return (self.entries.get(handle) orelse return null).placement;
}

/// The tilemap moved, turned or scaled to `placement`, its tiles with it. Nothing for a removed one.
pub fn setTransform(self: *TilemapSet, handle: Handle, placement: math.Mat4f) void {
    const entry = self.entries.get(handle) orelse return;
    entry.placement = placement;
    place(entry);
}

/// The tilemap drawn or not. Nothing for a removed one.
pub fn setVisible(self: *TilemapSet, handle: Handle, visible: bool) void {
    (self.entries.get(handle) orelse return).visible = visible;
}

/// `group`'s visible maps' tiles handed to `pass` for its next frame, in the order the maps were added.
pub fn draw(self: *const TilemapSet, group: Renderer2D.Group, pass: *SpritePass) std.mem.Allocator.Error!void {
    var it = self.entries.constIterator();
    while (it.next()) |entry| {
        const tilemap = entry.value;
        if (!tilemap.visible or !tilemap.group.eql(group)) continue;
        for (tilemap.placed) |tile| try pass.drawPlaced(tile);
    }
}

fn place(entry: *Entry) void {
    const placement: SpritePass.Affine = .fromMat4(entry.placement);
    for (entry.placed, entry.local) |*placed, local| placed.* = local.placeBy(placement);
}

fn free(self: *TilemapSet, entry: *const Entry) void {
    self.allocator.free(entry.local);
    self.allocator.free(entry.placed);
}

test "a moved map's tiles follow it with no assets" {
    var set: TilemapSet = .init(std.testing.allocator);
    defer set.deinit();
    const local = try std.testing.allocator.alloc(SpritePass.Placed, 2);
    const placed = try std.testing.allocator.alloc(SpritePass.Placed, 2);
    for (local, 0..) |*tile, x| tile.* = .fromQuad(.{ .transform = .{ .position = .{ .x = @floatFromInt(x), .y = 0, .z = 0 } }, .texture = null });
    var entry: Entry = .{ .group = .{ .index = 0, .generation = 0 }, .placement = math.Transform2D.identity.mat4(), .local = local, .placed = placed };
    place(&entry);
    const handle = try set.entries.create(entry);

    set.setTransform(handle, (math.Transform2D{ .position = .{ .x = 10, .y = 5, .z = 0.5 }, .rotation = std.math.pi / 2.0 }).mat4());
    // Turned a quarter: the second tile, one unit along x in the map, is one unit up from the first.
    const tiles = set.entries.get(handle).?.placed;
    try std.testing.expectApproxEqAbs(@as(f32, 10), tiles[1].data.affine.origin[0], 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 6), tiles[1].data.affine.origin[1], 1e-5);
    try std.testing.expectEqual(@as(f32, 0.5), tiles[1].data.affine.origin[2]);
}

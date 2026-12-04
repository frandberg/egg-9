//! The quads a map's cells make: one per filled cell, each palette entry resolved once.

const std = @import("std");
const math = @import("math");
const asset = @import("asset");
const core = @import("core");

const Renderer2D = @import("../Renderer2D.zig");
const AssetSet = @import("../../assets/AssetSet.zig");
const sprites = @import("../sprite/sprites.zig");

const Map = asset.Tilemap;

/// The `Renderer2D.Quad.sort_order` of every tile: below the default 0, so a map is the backdrop to
/// what stands at its depth — a crate on the ground, both at 0.5, is drawn over the ground whatever
/// order the two were handed to the renderer in. An app wanting something under a map at the map's
/// depth orders it lower still.
pub const backdrop_sort_order: i16 = -1;

/// One quad per non-empty cell, drawn at its atlas's scale (`pixels_per_unit`). Each palette entry is
/// resolved once through `assets` — loading its atlas if needed, and logging an unknown name once
/// rather than once per cell. The caller owns the slice; it is live data to keep and `draw` each frame.
///
/// `cells` is where the map lies: `math.Grid{ .placement = world, .pitch = map.cell_size }` for an entity placed at `world`.
/// Errors: a malformed atlas uuid in the map, a sprite name longer than a `SpriteRef` holds, and
/// `sprite.resolve`'s.
/// What building a map's quads fails with: loading its atlas, an atlas named by no uuid, and a
/// palette sprite the atlas lacks.
pub const BuildError = core.Assets.Error || asset.AtlasHandle.ParseError || error{AtlasSpriteUnknown};

/// What drawing a read map loads beside it, appended to `handles`: the atlas its palette's sprites are
/// in, as `buildQuads` loads it. A map naming its atlas by no uuid appends nothing, and `buildQuads`
/// refuses it by name.
pub fn listMapAssets(map: *const Map, allocator: std.mem.Allocator, handles: *std.ArrayList(asset.Handle)) std.mem.Allocator.Error!void {
    const atlas = asset.AtlasHandle.parse(map.atlas) catch return;
    try handles.append(allocator, .{ .atlas = atlas });
}

pub fn buildQuads(
    allocator: std.mem.Allocator,
    assets: *AssetSet,
    map: *const Map,
    cells: math.Grid,
) BuildError![]Renderer2D.Quad {
    const atlas = try asset.AtlasHandle.parse(map.atlas);
    const palette = try allocator.alloc(Renderer2D.Quad, map.palette.len);
    defer allocator.free(palette);
    // Resolved at the map's scale, so each palette quad is already the size — and, flipped, the
    // mirror — of a tile on this map; `placeTile` only moves and turns it.
    for (palette, map.palette) |*quad, tile| {
        quad.* = try sprites.resolve(assets, .{ .atlas_sprite = .{ .atlas = atlas, .name = try .fromText(tile.sprite) } }, .{
            .position = .{ .x = 0, .y = 0, .z = 0 },
            .scale = cells.placement.scale,
        });
    }
    return tileQuads(allocator, palette, map, cells);
}

/// One quad per filled cell, from the palette resolved at the origin: `buildQuads` once the assets
/// have answered, so it is tested without a device.
fn tileQuads(allocator: std.mem.Allocator, palette: []const Renderer2D.Quad, map: *const Map, cells: math.Grid) ![]Renderer2D.Quad {
    var quads: std.ArrayList(Renderer2D.Quad) = .empty;
    errdefer quads.deinit(allocator);
    for (0..map.height) |y| for (0..map.width) |x| {
        const index = map.findPaletteIndex(@intCast(x), @intCast(y)) orelse continue;
        var quad = placeTile(palette[index], cells, @intCast(x), @intCast(y));
        quad.sort_order = backdrop_sort_order;
        try quads.append(allocator, quad);
    };
    return quads.toOwnedSlice(allocator);
}

/// A palette quad resolved at the origin, moved to cell `(x, y)`. Its own translation is the sprite's
/// trim offset, which turns with the map like everything else.
fn placeTile(base: Renderer2D.Quad, cells: math.Grid, x: u32, y: u32) Renderer2D.Quad {
    const center = cells.cellToWorld(@floatFromInt(x), @floatFromInt(y));
    const offset = base.transform.position;
    const turned = math.rotate(.{ .x = offset.x, .y = offset.y }, cells.placement.rotation);
    var quad = base;
    quad.transform.position = .{
        .x = center.x + turned.x,
        .y = center.y + turned.y,
        .z = cells.placement.position.z + offset.z,
    };
    quad.transform.rotation = base.transform.rotation + cells.placement.rotation;
    return quad;
}

test "a map's tiles are one per filled cell, behind what stands at their depth" {
    // Ground, grass, nothing, ground: three filled cells.
    const map = Map{
        .atlas = "00000000-0000-4000-8000-0000000000a1",
        .width = 2,
        .height = 2,
        .palette = &.{ .{ .sprite = "ground", .solid = true }, .{ .sprite = "grass" } },
        .cells = &.{ 1, 2, 0, 1 },
    };
    var palette: [2]Renderer2D.Quad = undefined;
    for (&palette) |*quad| quad.* = .{ .transform = .identity, .texture = .next() };
    const quads = try tileQuads(std.testing.allocator, &palette, &map, .{ .placement = .{ .position = .{ .x = 0, .y = 0, .z = 0.5 }, .scale = .{ .x = 1, .y = 1 }, .rotation = 0 } });
    defer std.testing.allocator.free(quads);

    try std.testing.expectEqual(@as(usize, 3), quads.len);
    // A sprite at the same depth is a quad with the default order; every tile sorts before it.
    const sprite = Renderer2D.Quad{ .transform = .identity, .texture = palette[0].texture };
    for (quads) |quad| try std.testing.expect(quad.sort_order < sprite.sort_order);
}

test "a tile is placed on its cell, its trim offset turning with the map" {
    const base = Renderer2D.Quad{
        .transform = .{ .position = .{ .x = 0.25, .y = 0, .z = 0 }, .scale = .{ .x = 1, .y = 1 }, .rotation = 0 },
        .texture = .next(),
    };
    const cells = math.Grid{ .placement = .{ .position = .{ .x = 1, .y = 2, .z = 0.4 }, .rotation = std.math.pi / 2.0, .scale = .{ .x = 1, .y = 1 } } };
    const quad = placeTile(base, cells, 3, 1);
    // Cell (3, 1) is 3 right and 1 down locally; turned a quarter: 1 right and 3 up. The offset
    // (0.25, 0) turns to (0, 0.25).
    try std.testing.expectApproxEqAbs(@as(f32, 2), quad.transform.position.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 5.25), quad.transform.position.y, 1e-5);
    try std.testing.expectEqual(@as(f32, 0.4), quad.transform.position.z);
    try std.testing.expectEqual(cells.placement.rotation, quad.transform.rotation);
}

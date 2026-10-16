//! Tilemaps, drawn: `Tilemap`, the component, and the quads a map's cells make — the renderer's half of
//! a tilemap. What collides is physics' (`physics/tilemap/`), a component of its own on the same
//! entity: a component two systems consume is two components (root `CLAUDE.md`, Structure), sharing
//! the map and its grid from below — the `tilemap` asset, `math.Grid`.
//!
//! What every program with a tiled map writes, and gets wrong in a way that fails quietly: a quad per tile resolved
//! by name per cell repeats one atlas lookup hundreds of times. So `buildQuads` resolves each palette
//! entry once and places a copy per cell, behind whatever stands at the map's depth
//! (`backdrop_sort_order`).
//!
//! Cell `(x, y)` is column `x` of row `y`, row 0 at the top — the file's order — placed by the map's
//! grid (`math.Grid`): an entity's is `scene.Transform.grid(map.cell_size)`, whose scale stretches the
//! grid and its tiles alike, and a negative one mirrors the map.

const std = @import("std");
const math = @import("math");
const asset = @import("asset");

const Renderer2D = @import("../Renderer2D.zig");
const AssetSet = @import("../../assets/AssetSet.zig");
const sprites = @import("../sprite/sprites.zig");

/// The component: which map an entity draws.
pub const Tilemap = @import("Tilemap.zig");
const Map = asset.tilemap;

/// The `Renderer2D.Quad.sort_order` of every tile: below the default 0, so a map is the backdrop to
/// what stands at its depth — a crate on the ground, both at 0.5, is drawn over the ground whatever
/// order the two were handed to the renderer in. An applet wanting something under a map at the map's
/// depth orders it lower still.
pub const backdrop_sort_order: i16 = -1;

/// One quad per non-empty cell, drawn at its atlas's scale (`pixels_per_unit`). Each palette entry is resolved once
/// through `assets` — loading its atlas if needed, and logging an unknown name once rather than once
/// per cell. Caller owns the slice; it is live data to keep and `draw` each frame.
///
/// `cells` is where the map lies: `scene.Transform.grid(map.cell_size)` for an entity's.
pub fn buildQuads(
    allocator: std.mem.Allocator,
    assets: *AssetSet,
    map: *const Map,
    cells: math.Grid,
) ![]Renderer2D.Quad {
    const atlas = try asset.AtlasHandle.parse(map.atlas);
    const palette = try allocator.alloc(Renderer2D.Quad, map.palette.len);
    defer allocator.free(palette);
    // Resolved at the map's scale, so each palette quad is already the size — and, flipped, the
    // mirror — of a tile on this map; `placeTile` only moves and turns it.
    for (palette, map.palette) |*quad, tile| {
        quad.* = try sprites.resolve(assets, .{ .atlas = atlas, .name = try .fromText(tile.sprite) }, .{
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
        const cell = map.cells[y * map.width + x];
        if (cell == 0) continue;
        var quad = placeTile(palette[cell - 1], cells, @intCast(x), @intCast(y));
        quad.sort_order = backdrop_sort_order;
        try quads.append(allocator, quad);
    };
    return quads.toOwnedSlice(allocator);
}

/// A palette quad resolved at the origin, moved to cell `(x, y)`. Its own translation is the sprite's
/// trim offset, which turns with the map like everything else.
fn placeTile(base: Renderer2D.Quad, cells: math.Grid, x: u32, y: u32) Renderer2D.Quad {
    const centre = cells.cellToWorld(@floatFromInt(x), @floatFromInt(y));
    const offset = base.transform.translation;
    const turned = math.rotate(.{ .x = offset.x, .y = offset.y }, cells.placement.rotation);
    var quad = base;
    quad.transform.translation = .{
        .x = centre.x + turned.x,
        .y = centre.y + turned.y,
        .z = cells.placement.translation.z + offset.z,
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
    const quads = try tileQuads(std.testing.allocator, &palette, &map, .{ .placement = .{ .translation = .{ .x = 0, .y = 0, .z = 0.5 }, .scale = .{ .x = 1, .y = 1 }, .rotation = 0 } });
    defer std.testing.allocator.free(quads);

    try std.testing.expectEqual(@as(usize, 3), quads.len);
    // A sprite at the same depth is a quad with the default order; every tile sorts before it.
    const sprite = Renderer2D.Quad{ .transform = .identity, .texture = palette[0].texture };
    for (quads) |quad| try std.testing.expect(quad.sort_order < sprite.sort_order);
}

test "a tile is placed on its cell, its trim offset turning with the map" {
    const base = Renderer2D.Quad{
        .transform = .{ .translation = .{ .x = 0.25, .y = 0, .z = 0 }, .scale = .{ .x = 1, .y = 1 }, .rotation = 0 },
        .texture = .next(),
    };
    const cells = math.Grid{ .placement = .{ .translation = .{ .x = 1, .y = 2, .z = 0.4 }, .rotation = std.math.pi / 2.0, .scale = .{ .x = 1, .y = 1 } } };
    const quad = placeTile(base, cells, 3, 1);
    // Cell (3, 1) is 3 right and 1 down locally; turned a quarter: 1 right and 3 up. The offset
    // (0.25, 0) turns to (0, 0.25).
    try std.testing.expectApproxEqAbs(@as(f32, 2), quad.transform.translation.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 5.25), quad.transform.translation.y, 1e-5);
    try std.testing.expectEqual(@as(f32, 0.4), quad.transform.translation.z);
    try std.testing.expectEqual(cells.placement.rotation, quad.transform.rotation);
}

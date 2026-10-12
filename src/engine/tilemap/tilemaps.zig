//! Tilemaps: drawing one, and giving its solid tiles bodies.
//!
//! What every tiled game writes, and gets wrong in ways that fail quietly: a body per tile puts a seam
//! between every pair of tiles for a sliding body to catch on, and a quad per tile resolved by name per
//! cell repeats one atlas lookup hundreds of times. So:
//!
//! - `solidRects` merges solid cells into as few rectangles as cover them **exactly** — greedy: the
//!   widest run along a row, extended down while the rows below match. Not minimal (that is NP-hard in
//!   general), but exact, deterministic, and one rectangle for a flat floor however long it is.
//! - `addBodies` makes one static box per rectangle, through the entity's transform.
//! - `buildQuads` resolves each palette entry once and places a copy per cell.
//!
//! Merged colliders remove seams at the source; the narrow phase's internal-face culling
//! (`physics/`) still covers seams between *separate* bodies, such as two tilemaps side by side.
//!
//! Cell `(x, y)` is column `x` of row `y`, row 0 at the top — the file's order. Its centre sits at
//! `(x, -y) · cell_size` from the entity's transform, scaled and turned with it: the transform's scale
//! stretches the grid, its tiles and its bodies alike, and a negative one mirrors the map.

const std = @import("std");
const math = @import("math");
const core = @import("core");
const asset = @import("asset");

const Renderer2D = @import("../renderer2d/Renderer2D.zig");
const AtlasSet = @import("../sprite/AtlasSet.zig").AtlasSet;
const physics = @import("../physics/physics.zig");
const scene = @import("../scene/scene.zig");

pub const Tilemap = @import("Tilemap.zig");
const Map = asset.tilemap;

/// A rectangle of cells: columns `x..x+w`, rows `y..y+h`.
pub const CellRect = struct { x: u32, y: u32, w: u32, h: u32 };

/// The solid cells, merged into rectangles that cover each exactly once and nothing else. Caller owns
/// the slice.
pub fn solidRects(allocator: std.mem.Allocator, map: *const Map) ![]CellRect {
    var covered = try std.DynamicBitSetUnmanaged.initEmpty(allocator, map.cells.len);
    defer covered.deinit(allocator);
    var rects: std.ArrayList(CellRect) = .empty;
    errdefer rects.deinit(allocator);

    const free = struct {
        fn at(m: *const Map, done: *const std.DynamicBitSetUnmanaged, x: u32, y: u32) bool {
            const index = @as(usize, y) * m.width + x;
            const tile = m.tile(x, y) orelse return false;
            return tile.solid and !done.isSet(index);
        }
    }.at;

    for (0..map.height) |row| for (0..map.width) |column| {
        const x: u32 = @intCast(column);
        const y: u32 = @intCast(row);
        if (!free(map, &covered, x, y)) continue;
        // The widest run along this row, then as many rows below as match it all the way across.
        var w: u32 = 1;
        while (x + w < map.width and free(map, &covered, x + w, y)) w += 1;
        var h: u32 = 1;
        extend: while (y + h < map.height) : (h += 1) {
            for (x..x + w) |i| if (!free(map, &covered, @intCast(i), y + h)) break :extend;
        }
        for (y..y + h) |cy| covered.setRangeValue(.{ .start = cy * map.width + x, .end = cy * map.width + x + w }, true);
        try rects.append(allocator, .{ .x = x, .y = y, .w = w, .h = h });
    };
    return rects.toOwnedSlice(allocator);
}

/// Where a point given in cells — `(x, y)`, row 0 at the top, cell centres on whole numbers — lands
/// in the world under the entity's transform: scaled, then turned, then moved.
pub fn cellToWorld(transform: scene.Transform, cell_size: f32, x: f32, y: f32) math.Vec2f {
    const local = math.Vec2f{ .x = x * cell_size * transform.scale.x, .y = -y * cell_size * transform.scale.y };
    const cos = @cos(transform.rotation);
    const sin = @sin(transform.rotation);
    return .{
        .x = transform.position.x + local.x * cos - local.y * sin,
        .y = transform.position.y + local.x * sin + local.y * cos,
    };
}

/// One static box body per merged rectangle of solid tiles, each carrying `user` so a contact names
/// the tilemap's entity. Caller owns the returned handles.
pub fn addBodies(
    comptime User: type,
    allocator: std.mem.Allocator,
    world: *physics.World(User),
    map: *const Map,
    component: Tilemap,
    transform: scene.Transform,
    user: User,
) ![]physics.BodyHandle {
    const rects = try solidRects(allocator, map);
    defer allocator.free(rects);
    const handles = try allocator.alloc(physics.BodyHandle, rects.len);
    errdefer allocator.free(handles);

    for (rects, handles, 0..) |rect, *handle, added| {
        errdefer for (handles[0..added]) |h| world.remove(h);
        // A rectangle's centre in cells is halfway along it, counted from its first cell's centre.
        const centre = cellToWorld(
            transform,
            component.cell_size,
            @as(f32, @floatFromInt(rect.x)) + @as(f32, @floatFromInt(rect.w - 1)) / 2,
            @as(f32, @floatFromInt(rect.y)) + @as(f32, @floatFromInt(rect.h - 1)) / 2,
        );
        handle.* = try world.addFromDesc(.{
            .collider = .{
                .shape = .{ .box = .{ .half_extents = .{
                    .x = @as(f32, @floatFromInt(rect.w)) * component.cell_size / 2,
                    .y = @as(f32, @floatFromInt(rect.h)) * component.cell_size / 2,
                } } },
                .friction = component.friction,
            },
            .layer = component.layer,
            .mask = component.mask,
        }, centre, transform.rotation, transform.scale, user);
    }
    return handles;
}

/// One quad per non-empty cell, drawn at the game's art scale. Each palette entry is resolved once
/// through `atlases` — loading its atlas if needed, and logging an unknown name once rather than once
/// per cell. Caller owns the slice; it is live data to keep and `draw` each frame.
pub fn buildQuads(
    comptime config: core.Config,
    allocator: std.mem.Allocator,
    atlases: *AtlasSet(config),
    map: *const Map,
    component: Tilemap,
    transform: scene.Transform,
    world_per_pixel: f32,
) ![]Renderer2D.Quad {
    const atlas = try asset.AtlasHandle.parse(map.atlas);
    const palette = try allocator.alloc(Renderer2D.Quad, map.palette.len);
    defer allocator.free(palette);
    // Resolved at the map's scale, so each palette quad is already the size — and, flipped, the
    // mirror — of a tile on this map; `placeTile` only moves and turns it.
    for (palette, map.palette) |*quad, tile| {
        quad.* = try atlases.resolve(.{ .atlas = atlas, .name = try .fromText(tile.sprite) }, .{
            .position = .{ .x = 0, .y = 0, .z = 0 },
            .world_per_pixel = world_per_pixel,
            .scale = transform.scale,
        });
    }

    var quads: std.ArrayList(Renderer2D.Quad) = .empty;
    errdefer quads.deinit(allocator);
    for (0..map.height) |y| for (0..map.width) |x| {
        const cell = map.cells[y * map.width + x];
        if (cell == 0) continue;
        try quads.append(allocator, placeTile(palette[cell - 1], transform, component.cell_size, @intCast(x), @intCast(y)));
    };
    return quads.toOwnedSlice(allocator);
}

/// A palette quad resolved at the origin, moved to cell `(x, y)`. Its own translation is the sprite's
/// trim offset, which turns with the map like everything else.
fn placeTile(base: Renderer2D.Quad, transform: scene.Transform, cell_size: f32, x: u32, y: u32) Renderer2D.Quad {
    const centre = cellToWorld(transform, cell_size, @floatFromInt(x), @floatFromInt(y));
    const cos = @cos(transform.rotation);
    const sin = @sin(transform.rotation);
    const offset = base.transform.translation;
    var quad = base;
    quad.transform.translation = .{
        .x = centre.x + offset.x * cos - offset.y * sin,
        .y = centre.y + offset.x * sin + offset.y * cos,
        .z = transform.position.z + offset.z,
    };
    quad.transform.rotation = base.transform.rotation + transform.rotation;
    return quad;
}

fn testMap(comptime rows: []const []const u8) Map {
    const width = rows[0].len;
    const cells = comptime blk: {
        var result: [rows.len * width]u16 = undefined;
        for (rows, 0..) |row, y| for (row, 0..) |char, x| {
            result[y * width + x] = switch (char) {
                '#' => 1,
                '~' => 2,
                else => 0,
            };
        };
        break :blk result;
    };
    return .{
        .atlas = "23d87d0e-cb5a-4e3e-b8c0-63e03bee5ff8",
        .width = width,
        .height = rows.len,
        // `#` is solid, `~` is drawn but not solid.
        .palette = &.{ .{ .sprite = "ground", .solid = true }, .{ .sprite = "grass", .solid = false } },
        .cells = &cells,
    };
}

/// Every solid cell covered exactly once, nothing else covered: checked by painting the rectangles,
/// not by restating how they were found.
fn expectExactCover(map: *const Map, rects: []const CellRect) !void {
    const counts = try std.testing.allocator.alloc(u8, map.cells.len);
    defer std.testing.allocator.free(counts);
    @memset(counts, 0);
    for (rects) |rect| {
        try std.testing.expect(rect.w > 0 and rect.h > 0);
        try std.testing.expect(rect.x + rect.w <= map.width and rect.y + rect.h <= map.height);
        for (rect.y..rect.y + rect.h) |y| for (rect.x..rect.x + rect.w) |x| {
            counts[y * map.width + x] += 1;
        };
    }
    for (0..map.height) |y| for (0..map.width) |x| {
        const solid = if (map.tile(@intCast(x), @intCast(y))) |tile| tile.solid else false;
        try std.testing.expectEqual(@as(u8, if (solid) 1 else 0), counts[y * map.width + x]);
    };
}

test "a solid block is one rectangle, an L two, and holes and decoration stay uncovered" {
    const block = testMap(&.{ "####", "####", "####" });
    const block_rects = try solidRects(std.testing.allocator, &block);
    defer std.testing.allocator.free(block_rects);
    try std.testing.expectEqual(@as(usize, 1), block_rects.len);
    try expectExactCover(&block, block_rects);

    const ell = testMap(&.{ "#...", "#...", "####" });
    const ell_rects = try solidRects(std.testing.allocator, &ell);
    defer std.testing.allocator.free(ell_rects);
    try std.testing.expectEqual(@as(usize, 2), ell_rects.len);
    try expectExactCover(&ell, ell_rects);

    // A hole, and grass (drawn, not solid) on top: neither is covered.
    const holed = testMap(&.{ "~~~~", "####", "#.##", "####" });
    const holed_rects = try solidRects(std.testing.allocator, &holed);
    defer std.testing.allocator.free(holed_rects);
    try expectExactCover(&holed, holed_rects);
}

test "random maps are covered exactly" {
    var prng = std.Random.DefaultPrng.init(7);
    const random = prng.random();
    var cells: [12 * 9]u16 = undefined;
    for (0..200) |_| {
        for (&cells) |*cell| cell.* = random.uintLessThan(u16, 3);
        const map = Map{
            .atlas = "23d87d0e-cb5a-4e3e-b8c0-63e03bee5ff8",
            .width = 12,
            .height = 9,
            .palette = &.{ .{ .sprite = "ground", .solid = true }, .{ .sprite = "grass", .solid = false } },
            .cells = &cells,
        };
        const rects = try solidRects(std.testing.allocator, &map);
        defer std.testing.allocator.free(rects);
        try expectExactCover(&map, rects);
    }
}

test "bodies sit on their cells under a moved and turned map" {
    var world = physics.World(u32).init(std.testing.allocator);
    defer world.deinit();

    // One 2×1 run on the top row and a lone cell below its right end.
    const map = testMap(&.{ "##", ".#" });
    const transform = scene.Transform{ .position = .{ .x = 10, .y = 5, .z = 0.5 }, .rotation = std.math.pi / 2.0 };
    const handles = try addBodies(u32, std.testing.allocator, &world, &map, .{ .map = .fromInt(0x00000000_0000_4000_8000_000000000001), .cell_size = 2 }, transform, 42);
    defer std.testing.allocator.free(handles);
    try std.testing.expectEqual(@as(usize, 2), handles.len);

    // Turned a quarter anticlockwise, "right" becomes "up" and "down" becomes "right": the run's
    // centre is half a cell (1 unit) up from the origin, the lone cell one cell right and one up.
    const run = world.get(handles[0]).?;
    try std.testing.expectApproxEqAbs(@as(f32, 10), run.position.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 6), run.position.y, 1e-5);
    try std.testing.expectEqual(@as(f32, 2), run.collider.shape.box.half_extents.x);
    try std.testing.expectEqual(@as(f32, 1), run.collider.shape.box.half_extents.y);
    try std.testing.expectEqual(transform.rotation, run.rotation);
    try std.testing.expectEqual(@as(u32, 42), run.user);
    try std.testing.expectEqual(physics.Kind.static, run.kind);

    const lone = world.get(handles[1]).?;
    try std.testing.expectApproxEqAbs(@as(f32, 12), lone.position.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 7), lone.position.y, 1e-5);
}

test "a scaled map spreads its cells and grows its bodies with the scale" {
    var world = physics.World(u32).init(std.testing.allocator);
    defer world.deinit();

    // One 2×1 run, on a map stretched 2× across and 3× up.
    const map = testMap(&.{"##"});
    const transform = scene.Transform{ .position = .{ .x = 0, .y = 0, .z = 0 }, .scale = .{ .x = 2, .y = 3 } };
    try std.testing.expectEqual(math.Vec2f{ .x = 2, .y = -3 }, cellToWorld(transform, 1, 1, 1));

    const handles = try addBodies(u32, std.testing.allocator, &world, &map, .{ .map = .fromInt(0x00000000_0000_4000_8000_000000000001) }, transform, 1);
    defer std.testing.allocator.free(handles);
    const run = world.get(handles[0]).?;
    // Its centre is half a cell right of the first cell's centre, stretched: x = 0.5 · 2.
    try std.testing.expectApproxEqAbs(@as(f32, 1), run.position.x, 1e-6);
    try std.testing.expectEqual(math.Vec2f{ .x = 2, .y = 1.5 }, run.collider.shape.box.half_extents);
}

test "a tile is placed on its cell, its trim offset turning with the map" {
    const base = Renderer2D.Quad{
        .transform = .{ .translation = .{ .x = 0.25, .y = 0, .z = 0 }, .scale = .{ .x = 1, .y = 1 }, .rotation = 0 },
        .texture = .next(),
    };
    const transform = scene.Transform{ .position = .{ .x = 1, .y = 2, .z = 0.4 }, .rotation = std.math.pi / 2.0 };
    const quad = placeTile(base, transform, 1, 3, 1);
    // Cell (3, 1) is 3 right and 1 down locally; turned a quarter: 1 right and 3 up. The offset
    // (0.25, 0) turns to (0, 0.25).
    try std.testing.expectApproxEqAbs(@as(f32, 2), quad.transform.translation.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 5.25), quad.transform.translation.y, 1e-5);
    try std.testing.expectEqual(@as(f32, 0.4), quad.transform.translation.z);
    try std.testing.expectEqual(transform.rotation, quad.transform.rotation);
}

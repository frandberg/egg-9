//! Tilemaps, collided: `TilemapCollider`, the component, and the static bodies a map's solid cells
//! make — physics' half of a tilemap. What draws one is the renderer's (`renderer2d/tilemap/`), a
//! component of its own on the same entity: a component two systems consume is two components (root
//! `CLAUDE.md`, Structure), sharing the map and its grid from below — the `tilemap` asset, `math.Grid`.
//!
//! What every program with a tiled map writes, and gets wrong in a way that fails quietly: a body per tile puts a
//! seam between every pair of tiles for a sliding body to catch on. So:
//!
//! - `solidRects` merges solid cells into as few rectangles as cover them **exactly** — greedy: the
//!   widest run along a row, extended down while the rows below match. Not minimal (that is NP-hard in
//!   general), but exact, deterministic, and one rectangle for a flat floor however long it is. Only
//!   cells that collide alike merge, and only where their colliders meet: a plank row is one box, two
//!   stacked plank rows are two.
//! - `bodies` describes one static box per rectangle, inset as its tiles are; `addBodies` adds them to
//!   a world, on the map's grid.
//!
//! Merged colliders remove seams at the source; the narrow phase's internal-face culling still covers
//! seams between *separate* bodies, such as two tilemaps side by side.

const std = @import("std");
const math = @import("math");
const asset = @import("asset");

const World = @import("../World.zig").World;
const BodyHandle = @import("../World.zig").BodyHandle;
const Kind = @import("../World.zig").Kind;
const BodyDesc = @import("../BodyDesc.zig");

/// The component: which map's solid cells collide, and how.
pub const TilemapCollider = @import("TilemapCollider.zig");
const Map = asset.tilemap;

/// A rectangle of cells that collide alike: columns `x..x+w`, rows `y..y+h`, and how its cells collide.
pub const CellRect = struct {
    x: u32,
    y: u32,
    w: u32,
    h: u32,
    one_way: bool = false,
    /// The collider's inset from the rectangle's edges, in cells. A rectangle wider than one cell has no
    /// side inset and one taller no top or bottom inset, since those never merge (`solidRects`).
    inset: Map.Inset = .{},
};

/// The solid cells, merged into rectangles that cover each exactly once and nothing else. Caller owns
/// the slice.
///
/// **Only cells that collide alike merge** (`Tile.collidesLike`), and only along an axis their colliders
/// fill: a side inset leaves a gap between neighbours that one wide box would close, a top or bottom
/// inset a gap between rows. One-way cells never merge downward either — stacked planks are separate
/// ledges, each passable from below, and one tall one-way box would let a body through the lower ledge
/// and stand it on the upper.
pub fn solidRects(allocator: std.mem.Allocator, map: *const Map) ![]CellRect {
    var covered = try std.DynamicBitSetUnmanaged.initEmpty(allocator, map.cells.len);
    defer covered.deinit(allocator);
    var rects: std.ArrayList(CellRect) = .empty;
    errdefer rects.deinit(allocator);

    const free = struct {
        fn at(m: *const Map, done: *const std.DynamicBitSetUnmanaged, x: u32, y: u32, like: Map.Tile) bool {
            const index = @as(usize, y) * m.width + x;
            const tile = m.tile(x, y) orelse return false;
            return tile.solid and tile.collidesLike(like) and !done.isSet(index);
        }
    }.at;

    for (0..map.height) |row| for (0..map.width) |column| {
        const x: u32 = @intCast(column);
        const y: u32 = @intCast(row);
        const start = map.tile(x, y) orelse continue;
        if (!free(map, &covered, x, y, start)) continue;
        // The widest run along this row, then as many rows below as match it all the way across.
        var w: u32 = 1;
        if (start.inset.left == 0 and start.inset.right == 0) {
            while (x + w < map.width and free(map, &covered, x + w, y, start)) w += 1;
        }
        var h: u32 = 1;
        if (start.inset.top == 0 and start.inset.bottom == 0 and !start.one_way) {
            extend: while (y + h < map.height) : (h += 1) {
                for (x..x + w) |i| if (!free(map, &covered, @intCast(i), y + h, start)) break :extend;
            }
        }
        for (y..y + h) |cy| covered.setRangeValue(.{ .start = cy * map.width + x, .end = cy * map.width + x + w }, true);
        try rects.append(allocator, .{ .x = x, .y = y, .w = w, .h = h, .one_way = start.one_way, .inset = start.inset });
    };
    return rects.toOwnedSlice(allocator);
}

/// A body one merged rectangle of tiles makes: its authored description, and where in the world its
/// centre lands. The collider is in the map's own frame and unscaled — `World.addFromDesc` (or
/// `Collider.scaled`) applies the grid's scale and turn, as for any entity.
pub const TileBody = struct {
    desc: BodyDesc,
    position: math.Vec2f,
};

/// The bodies a tilemap's solid tiles make — one static box per merged rectangle, inset and one-way as
/// its tiles are — without a world. What `addBodies` adds, for anything that must agree with it about
/// where a plank's collider is (a debug outline, a query before the world exists). Caller owns the
/// slice.
///
/// `cells` is where the map lies: `scene.Transform.grid(map.cell_size)` for an entity's.
pub fn bodies(allocator: std.mem.Allocator, map: *const Map, component: TilemapCollider, cells: math.Grid) ![]TileBody {
    const rects = try solidRects(allocator, map);
    defer allocator.free(rects);
    const result = try allocator.alloc(TileBody, rects.len);
    for (rects, result) |rect, *body| {
        const w: f32 = @floatFromInt(rect.w);
        const h: f32 = @floatFromInt(rect.h);
        const inset = rect.inset;
        // A rectangle's centre in cells is halfway along it, counted from its first cell's centre.
        body.* = .{
            .position = cells.cellToWorld(@as(f32, @floatFromInt(rect.x)) + (w - 1) / 2, @as(f32, @floatFromInt(rect.y)) + (h - 1) / 2),
            .desc = .{
                .collider = .{
                    .shape = .{ .box = .{ .half_extents = .{
                        .x = (w - inset.left - inset.right) * cells.pitch / 2,
                        .y = (h - inset.top - inset.bottom) * cells.pitch / 2,
                    } } },
                    // In the map's frame, y up: an inset from the bottom lifts the collider's centre.
                    .offset = .{
                        .x = (inset.left - inset.right) * cells.pitch / 2,
                        .y = (inset.bottom - inset.top) * cells.pitch / 2,
                    },
                    .friction = component.friction,
                },
                .one_way = rect.one_way,
                .layer = component.layer,
                .mask = component.mask,
            },
        };
    }
    return result;
}

/// One static body per merged rectangle of solid tiles (`bodies`), each carrying `user` so a contact
/// names the tilemap's entity. Caller owns the returned handles.
pub fn addBodies(
    comptime User: type,
    allocator: std.mem.Allocator,
    world: *World(User),
    map: *const Map,
    component: TilemapCollider,
    cells: math.Grid,
    user: User,
) ![]BodyHandle {
    const descs = try bodies(allocator, map, component, cells);
    defer allocator.free(descs);
    const handles = try allocator.alloc(BodyHandle, descs.len);
    errdefer allocator.free(handles);

    for (descs, handles, 0..) |body, *handle, added| {
        errdefer for (handles[0..added]) |h| world.remove(h);
        handle.* = try world.addFromDesc(body.desc, body.position, cells.placement.rotation, cells.placement.scale, user);
    }
    return handles;
}


/// `#` is solid, `~` drawn but not solid, `=` a one-way plank (the top three eighths of its cell),
/// `|` a post inset from both sides, `^` a whole cell that is one-way.
const test_palette = [_]Map.Tile{
    .{ .sprite = "ground", .solid = true },
    .{ .sprite = "grass", .solid = false },
    .{ .sprite = "plank", .solid = true, .one_way = true, .inset = .{ .bottom = 0.625 } },
    .{ .sprite = "post", .solid = true, .inset = .{ .left = 0.25, .right = 0.25 } },
    .{ .sprite = "ledge", .solid = true, .one_way = true },
};

fn testMap(comptime rows: []const []const u8) Map {
    const width = rows[0].len;
    const cells = comptime blk: {
        var result: [rows.len * width]u16 = undefined;
        for (rows, 0..) |row, y| for (row, 0..) |char, x| {
            result[y * width + x] = switch (char) {
                '#' => 1,
                '~' => 2,
                '=' => 3,
                '|' => 4,
                '^' => 5,
                else => 0,
            };
        };
        break :blk result;
    };
    return .{
        .atlas = "00000000-0000-4000-8000-0000000000a1",
        .width = width,
        .height = rows.len,
        .palette = &test_palette,
        .cells = &cells,
    };
}

/// Every solid cell covered exactly once, nothing else covered, and every rectangle's cells colliding
/// as the rectangle says: checked by painting the rectangles, not by restating how they were found.
fn expectExactCover(map: *const Map, rects: []const CellRect) !void {
    const counts = try std.testing.allocator.alloc(u8, map.cells.len);
    defer std.testing.allocator.free(counts);
    @memset(counts, 0);
    for (rects) |rect| {
        try std.testing.expect(rect.w > 0 and rect.h > 0);
        try std.testing.expect(rect.x + rect.w <= map.width and rect.y + rect.h <= map.height);
        for (rect.y..rect.y + rect.h) |y| for (rect.x..rect.x + rect.w) |x| {
            counts[y * map.width + x] += 1;
            if (map.tile(@intCast(x), @intCast(y))) |tile| {
                try std.testing.expectEqual(rect.one_way, tile.one_way);
                try std.testing.expectEqual(rect.inset, tile.inset);
            }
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
        for (&cells) |*cell| cell.* = random.uintLessThan(u16, test_palette.len + 1);
        const map = Map{
            .atlas = "00000000-0000-4000-8000-0000000000a1",
            .width = 12,
            .height = 9,
            .palette = &test_palette,
            .cells = &cells,
        };
        const rects = try solidRects(std.testing.allocator, &map);
        defer std.testing.allocator.free(rects);
        try expectExactCover(&map, rects);
    }
}

test "planks merge along a row only, and side-inset posts only downward" {
    const map = testMap(&.{ "====", "====", "|||.", "|||." });
    const rects = try solidRects(std.testing.allocator, &map);
    defer std.testing.allocator.free(rects);
    try expectExactCover(&map, rects);
    // Two plank rows, not one block: stacked planks are separate ledges. Three posts, each two tall:
    // their side insets leave gaps between neighbours that one wide box would close, but nothing
    // between a post and the post below it.
    try std.testing.expectEqual(@as(usize, 5), rects.len);
    for (rects[0..2]) |plank| {
        try std.testing.expectEqual(@as(u32, 4), plank.w);
        try std.testing.expectEqual(@as(u32, 1), plank.h);
    }
    for (rects[2..]) |post| {
        try std.testing.expectEqual(@as(u32, 1), post.w);
        try std.testing.expectEqual(@as(u32, 2), post.h);
    }
}

test "whole one-way cells merge along a row but never down" {
    // No inset to stop it, yet two rows of one-way cells are two ledges: one tall one-way box would let
    // a body up through the lower and stand it on the upper.
    const map = testMap(&.{ "^^^", "^^^" });
    const rects = try solidRects(std.testing.allocator, &map);
    defer std.testing.allocator.free(rects);
    try expectExactCover(&map, rects);
    try std.testing.expectEqual(@as(usize, 2), rects.len);
    try std.testing.expectEqual(@as(u32, 3), rects[0].w);
}

test "a plank's body is the top of its cell and lets things up through it" {
    const map = testMap(&.{"=="});
    const descs = try bodies(std.testing.allocator, &map, .{ .map = .fromInt(0x00000000_0000_4000_8000_000000000001) }, .{ .placement = .identity });
    defer std.testing.allocator.free(descs);
    try std.testing.expectEqual(@as(usize, 1), descs.len);
    const collider = descs[0].desc.collider;
    // The top three eighths of the two cells, merged: half a cell wide per cell, 3/16 tall, its centre
    // 5/16 above the cell's.
    try std.testing.expectEqual(math.Vec2f{ .x = 1, .y = 0.1875 }, collider.shape.box.half_extents);
    try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 0.3125 }, collider.offset);
    try std.testing.expect(descs[0].desc.one_way);
    try std.testing.expectEqual(math.Vec2f{ .x = 0.5, .y = 0 }, descs[0].position);
}

test "bodies sit on their cells under a moved and turned map" {
    var world = World(u32).init(std.testing.allocator);
    defer world.deinit();

    // One 2×1 run on the top row and a lone cell below its right end.
    const map = testMap(&.{ "##", ".#" });
    const cells = math.Grid{
        .placement = .{ .translation = .{ .x = 10, .y = 5, .z = 0.5 }, .rotation = std.math.pi / 2.0, .scale = .{ .x = 1, .y = 1 } },
        .pitch = 2,
    };
    const handles = try addBodies(u32, std.testing.allocator, &world, &map, .{ .map = .fromInt(0x00000000_0000_4000_8000_000000000001) }, cells, 42);
    defer std.testing.allocator.free(handles);
    try std.testing.expectEqual(@as(usize, 2), handles.len);

    // Turned a quarter anticlockwise, "right" becomes "up" and "down" becomes "right": the run's
    // centre is half a cell (1 unit) up from the origin, the lone cell one cell right and one up.
    const run = world.get(handles[0]).?;
    try std.testing.expectApproxEqAbs(@as(f32, 10), run.position.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 6), run.position.y, 1e-5);
    try std.testing.expectEqual(@as(f32, 2), run.collider.shape.box.half_extents.x);
    try std.testing.expectEqual(@as(f32, 1), run.collider.shape.box.half_extents.y);
    try std.testing.expectEqual(cells.placement.rotation, run.rotation);
    try std.testing.expectEqual(@as(u32, 42), run.user);
    try std.testing.expectEqual(Kind.static, run.kind);

    const lone = world.get(handles[1]).?;
    try std.testing.expectApproxEqAbs(@as(f32, 12), lone.position.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 7), lone.position.y, 1e-5);
}

test "a scaled map grows its bodies with the scale" {
    var world = World(u32).init(std.testing.allocator);
    defer world.deinit();

    // One 2×1 run, on a map stretched 2× across and 3× up.
    const map = testMap(&.{"##"});
    const cells = math.Grid{ .placement = .{ .translation = .{ .x = 0, .y = 0, .z = 0 }, .scale = .{ .x = 2, .y = 3 }, .rotation = 0 } };

    const handles = try addBodies(u32, std.testing.allocator, &world, &map, .{ .map = .fromInt(0x00000000_0000_4000_8000_000000000001) }, cells, 1);
    defer std.testing.allocator.free(handles);
    const run = world.get(handles[0]).?;
    // Its centre is half a cell right of the first cell's centre, stretched: x = 0.5 · 2.
    try std.testing.expectApproxEqAbs(@as(f32, 1), run.position.x, 1e-6);
    try std.testing.expectEqual(math.Vec2f{ .x = 2, .y = 1.5 }, run.collider.shape.box.half_extents);
}


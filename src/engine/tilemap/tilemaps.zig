//! Tilemaps: drawing one, and giving its solid tiles bodies.
//!
//! What every tiled game writes, and gets wrong in ways that fail quietly: a body per tile puts a seam
//! between every pair of tiles for a sliding body to catch on, and a quad per tile resolved by name per
//! cell repeats one atlas lookup hundreds of times. So:
//!
//! - `solidRects` merges solid cells into as few rectangles as cover them **exactly** — greedy: the
//!   widest run along a row, extended down while the rows below match. Not minimal (that is NP-hard in
//!   general), but exact, deterministic, and one rectangle for a flat floor however long it is. Only
//!   cells that collide alike merge, and only where their colliders meet: a plank row is one box, two
//!   stacked plank rows are two.
//! - `bodies` describes one static box per rectangle, inset as its tiles are; `addBodies` adds them to
//!   a world, through the entity's transform.
//! - `buildQuads` resolves each palette entry once and places a copy per cell, behind whatever stands
//!   at the map's depth (`backdrop_sort_order`).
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
const AssetSet = @import("../assets/AssetSet.zig");
const sprites = @import("../sprite/sprites.zig");
const physics = @import("../physics/physics.zig");
const scene = @import("../scene/scene.zig");

pub const Tilemap = @import("Tilemap.zig");
const Map = asset.tilemap;

/// The `Renderer2D.Quad.sort_order` of every tile: below the default 0, so a map is the backdrop to
/// what stands at its depth — a crate on the ground, both at 0.5, is drawn over the ground whatever
/// order the two were handed to the renderer in. A game wanting something under a map at the map's
/// depth orders it lower still.
pub const backdrop_sort_order: i16 = -1;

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

/// Where a world point lands in cells — fractional, cell centres on whole numbers, row 0 at the top:
/// `cellToWorld` inverted. Rounded, it is the cell under a point (`cellAt`): under the player's feet,
/// under the cursor.
pub fn worldToCell(transform: scene.Transform, cell_size: f32, point: math.Vec2f) math.Vec2f {
    const dx = point.x - transform.position.x;
    const dy = point.y - transform.position.y;
    const cos = @cos(transform.rotation);
    const sin = @sin(transform.rotation);
    // Undo the turn, then the scale and the cell size; y counts down in cells.
    const local_x = dx * cos + dy * sin;
    const local_y = -dx * sin + dy * cos;
    return .{ .x = local_x / (cell_size * transform.scale.x), .y = -local_y / (cell_size * transform.scale.y) };
}

/// The cell under a world point, or `null` outside the map.
pub fn cellAt(map: *const Map, transform: scene.Transform, cell_size: f32, point: math.Vec2f) ?struct { x: u32, y: u32 } {
    const cell = worldToCell(transform, cell_size, point);
    const x = @round(cell.x);
    const y = @round(cell.y);
    if (!(x >= 0 and y >= 0 and x < @as(f32, @floatFromInt(map.width)) and y < @as(f32, @floatFromInt(map.height)))) return null;
    return .{ .x = @intFromFloat(x), .y = @intFromFloat(y) };
}

/// The rectangle a tilemap covers, empty cells included, as the transform of a unit quad: the map's
/// extent — a level's bounds, a camera's limits, an outline or a pick of the map as one thing.
pub fn bounds(map: *const Map, component: Tilemap, transform: scene.Transform) math.Transform2D {
    const centre = cellToWorld(
        transform,
        component.cell_size,
        @as(f32, @floatFromInt(map.width - 1)) / 2,
        @as(f32, @floatFromInt(map.height - 1)) / 2,
    );
    return .{
        .translation = .{ .x = centre.x, .y = centre.y, .z = transform.position.z },
        .rotation = transform.rotation,
        .scale = .{
            .x = @as(f32, @floatFromInt(map.width)) * component.cell_size * transform.scale.x,
            .y = @as(f32, @floatFromInt(map.height)) * component.cell_size * transform.scale.y,
        },
    };
}

/// A body one merged rectangle of tiles makes: its authored description, and where in the world its
/// centre lands. The collider is in the map's own frame and unscaled — `World.addFromDesc` (or
/// `Collider.scaled`) applies the transform's scale and turn, as for any entity.
pub const TileBody = struct {
    desc: physics.BodyDesc,
    position: math.Vec2f,
};

/// The bodies a tilemap's solid tiles make — one static box per merged rectangle, inset and one-way as
/// its tiles are — without a world. What `addBodies` adds, for anything that must agree with it about
/// where a plank's collider is (a debug outline, a query before the world exists). Caller owns the
/// slice.
pub fn bodies(allocator: std.mem.Allocator, map: *const Map, component: Tilemap, transform: scene.Transform) ![]TileBody {
    const rects = try solidRects(allocator, map);
    defer allocator.free(rects);
    const result = try allocator.alloc(TileBody, rects.len);
    for (rects, result) |rect, *body| {
        const w: f32 = @floatFromInt(rect.w);
        const h: f32 = @floatFromInt(rect.h);
        const inset = rect.inset;
        // A rectangle's centre in cells is halfway along it, counted from its first cell's centre.
        body.* = .{
            .position = cellToWorld(transform, component.cell_size, @as(f32, @floatFromInt(rect.x)) + (w - 1) / 2, @as(f32, @floatFromInt(rect.y)) + (h - 1) / 2),
            .desc = .{
                .collider = .{
                    .shape = .{ .box = .{ .half_extents = .{
                        .x = (w - inset.left - inset.right) * component.cell_size / 2,
                        .y = (h - inset.top - inset.bottom) * component.cell_size / 2,
                    } } },
                    // In the map's frame, y up: an inset from the bottom lifts the collider's centre.
                    .offset = .{
                        .x = (inset.left - inset.right) * component.cell_size / 2,
                        .y = (inset.bottom - inset.top) * component.cell_size / 2,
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
    world: *physics.World(User),
    map: *const Map,
    component: Tilemap,
    transform: scene.Transform,
    user: User,
) ![]physics.BodyHandle {
    const descs = try bodies(allocator, map, component, transform);
    defer allocator.free(descs);
    const handles = try allocator.alloc(physics.BodyHandle, descs.len);
    errdefer allocator.free(handles);

    for (descs, handles, 0..) |body, *handle, added| {
        errdefer for (handles[0..added]) |h| world.remove(h);
        handle.* = try world.addFromDesc(body.desc, body.position, transform.rotation, transform.scale, user);
    }
    return handles;
}

/// One quad per non-empty cell, drawn at its atlas's scale (`pixels_per_unit`). Each palette entry is resolved once
/// through `assets` — loading its atlas if needed, and logging an unknown name once rather than once
/// per cell. Caller owns the slice; it is live data to keep and `draw` each frame.
pub fn buildQuads(
    allocator: std.mem.Allocator,
    assets: *AssetSet,
    map: *const Map,
    component: Tilemap,
    transform: scene.Transform,
) ![]Renderer2D.Quad {
    const atlas = try asset.AtlasHandle.parse(map.atlas);
    const palette = try allocator.alloc(Renderer2D.Quad, map.palette.len);
    defer allocator.free(palette);
    // Resolved at the map's scale, so each palette quad is already the size — and, flipped, the
    // mirror — of a tile on this map; `placeTile` only moves and turns it.
    for (palette, map.palette) |*quad, tile| {
        quad.* = try sprites.resolve(assets, .{ .atlas = atlas, .name = try .fromText(tile.sprite) }, .{
            .position = .{ .x = 0, .y = 0, .z = 0 },
            .scale = transform.scale,
        });
    }
    return tileQuads(allocator, palette, map, component.cell_size, transform);
}

/// One quad per filled cell, from the palette resolved at the origin: `buildQuads` once the assets
/// have answered, so it is tested without a device.
fn tileQuads(allocator: std.mem.Allocator, palette: []const Renderer2D.Quad, map: *const Map, cell_size: f32, transform: scene.Transform) ![]Renderer2D.Quad {
    var quads: std.ArrayList(Renderer2D.Quad) = .empty;
    errdefer quads.deinit(allocator);
    for (0..map.height) |y| for (0..map.width) |x| {
        const cell = map.cells[y * map.width + x];
        if (cell == 0) continue;
        var quad = placeTile(palette[cell - 1], transform, cell_size, @intCast(x), @intCast(y));
        quad.sort_order = backdrop_sort_order;
        try quads.append(allocator, quad);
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
        .atlas = "23d87d0e-cb5a-4e3e-b8c0-63e03bee5ff8",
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
            .atlas = "23d87d0e-cb5a-4e3e-b8c0-63e03bee5ff8",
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
    const descs = try bodies(std.testing.allocator, &map, .{ .map = .fromInt(0x00000000_0000_4000_8000_000000000001) }, .{ .position = .{ .x = 0, .y = 0, .z = 0 } });
    defer std.testing.allocator.free(descs);
    try std.testing.expectEqual(@as(usize, 1), descs.len);
    const collider = descs[0].desc.collider;
    // The sandbox's planks as entities had exactly this collider: half a cell wide per cell, 3/16 tall,
    // its centre 5/16 above the cell's.
    try std.testing.expectEqual(math.Vec2f{ .x = 1, .y = 0.1875 }, collider.shape.box.half_extents);
    try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 0.3125 }, collider.offset);
    try std.testing.expect(descs[0].desc.one_way);
    try std.testing.expectEqual(math.Vec2f{ .x = 0.5, .y = 0 }, descs[0].position);
}

test "a world point maps back to its cell under a moved, turned, scaled and flipped map" {
    const transform = scene.Transform{ .position = .{ .x = 3, .y = -2, .z = 0 }, .rotation = 0.7, .scale = .{ .x = -1.5, .y = 2 } };
    const point = cellToWorld(transform, 0.5, 4, 2);
    const back = worldToCell(transform, 0.5, point);
    try std.testing.expectApproxEqAbs(@as(f32, 4), back.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 2), back.y, 1e-4);

    const map = testMap(&.{ "#####", "#####", "#####" });
    const cell = cellAt(&map, transform, 0.5, point).?;
    try std.testing.expectEqual(@as(u32, 4), cell.x);
    try std.testing.expectEqual(@as(u32, 2), cell.y);
    try std.testing.expectEqual(null, cellAt(&map, transform, 0.5, cellToWorld(transform, 0.5, 5, 0)));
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

test "a map's tiles are one per filled cell, behind what stands at their depth" {
    const map = testMap(&.{ "#~", " #" });
    var palette: [test_palette.len]Renderer2D.Quad = undefined;
    for (&palette) |*quad| quad.* = .{ .transform = .identity, .texture = .next() };
    const quads = try tileQuads(std.testing.allocator, &palette, &map, 1, .{ .position = .{ .x = 0, .y = 0, .z = 0.5 } });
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
    const transform = scene.Transform{ .position = .{ .x = 1, .y = 2, .z = 0.4 }, .rotation = std.math.pi / 2.0 };
    const quad = placeTile(base, transform, 1, 3, 1);
    // Cell (3, 1) is 3 right and 1 down locally; turned a quarter: 1 right and 3 up. The offset
    // (0.25, 0) turns to (0, 0.25).
    try std.testing.expectApproxEqAbs(@as(f32, 2), quad.transform.translation.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 5.25), quad.transform.translation.y, 1e-5);
    try std.testing.expectEqual(@as(f32, 0.4), quad.transform.translation.z);
    try std.testing.expectEqual(transform.rotation, quad.transform.rotation);
}

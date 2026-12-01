//! What a scene draws over, as one box: what a camera that frames a level, or keeps to it, needs.
//! It reads the renderer's components — `Sprite`, `Tilemap`, `Text` and `Shape` — and asks each how it
//! is drawn, so the box is what the renderer draws, not a guess around each position.

const std = @import("std");
const math = @import("math");
const scene = @import("scene2d.zig");
const Hierarchy = @import("../scene/hierarchy.zig").Hierarchy(scene.Scene2D);
const findSpace = @import("space.zig").findSpace;
const AssetSet = @import("../assets/AssetSet.zig");
const sprites = @import("../renderer2d/sprite/sprites.zig");
const texts = @import("../renderer2d/text/texts.zig");

/// The box around everything `authored` draws, each entity where `placed` (its hierarchy) puts it in
/// the world: each sprite's quad as the renderer draws it — sized by its art, turned and scaled — each
/// tilemap's whole grid, empty cells included, each text's glyphs as they are written, and each
/// shape's square or rectangle. What is on the screen layer (`findSpace`) is not in the world, and is
/// left out. `empty` (`isEmpty`) for a scene that draws nothing. What it draws is loaded through `assets`; what
/// cannot be — a sprite its atlas lacks, a map that will not load — draws nothing and is left out, as
/// the renderer would leave it. Out of memory, no box: `error.OutOfMemory`, never a smaller box.
pub fn measureDrawnBounds(authored: *const scene.Scene2D, placed: *const Hierarchy, assets: *AssetSet) std.mem.Allocator.Error!math.AABB2f {
    var bounds = math.AABB2f.empty;
    var drawn = authored.constQuery(&.{ .transform, .sprite });
    while (drawn.next()) |entity| {
        if (findSpace(authored, placed, entity.uuid) != .world) continue;
        const quad = sprites.resolve(assets, entity.sprite.source, entity.sprite.placeAt(placed.world(entity.uuid))) catch |err| switch (err) {
            error.OutOfMemory => |e| return e,
            else => continue,
        };
        bounds = bounds.merge(quad.transform.bounds());
    }
    var maps = authored.constQuery(&.{ .transform, .tilemap });
    while (maps.next()) |entity| {
        const map = assets.loadTilemap(entity.tilemap.map) catch |err| switch (err) {
            error.OutOfMemory => |e| return e,
            else => continue,
        };
        const cells: math.Grid = .{ .placement = placed.world(entity.uuid), .pitch = map.cell_size };
        bounds = bounds.merge(cells.bounds(map.width, map.height).bounds());
    }
    var written = authored.constQuery(&.{ .transform, .text });
    while (written.next()) |entity| {
        if (findSpace(authored, placed, entity.uuid) != .world) continue;
        const font = assets.loadFont(entity.text.font) catch |err| switch (err) {
            error.OutOfMemory => |e| return e,
            else => continue,
        };
        const covered = texts.measureBounds(font, entity.text.string.text(), entity.text.placeAt(placed.world(entity.uuid))) catch continue;
        if (covered) |rectangle| bounds = bounds.merge(rectangle.bounds());
    }
    var shaped = authored.constQuery(&.{ .transform, .shape });
    while (shaped.next()) |entity| {
        if (findSpace(authored, placed, entity.uuid) != .world) continue;
        bounds = bounds.merge(entity.shape.placeAt(placed.world(entity.uuid)).transform.bounds());
    }
    return bounds;
}

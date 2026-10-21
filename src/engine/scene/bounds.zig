//! What a scene draws over, as one box: what a camera that frames a level, or keeps to it, needs.
//!
//! **The scene's, above the systems**: it reads the renderer's components — `Sprite`, `Tilemap` and
//! `Text` — as `Components` names them, and asks each system how its own is drawn. An app framing
//! its level wrote it by hand (a sprite guessed at a unit square around its position), and the editor
//! wrote it again through its own drawing.

const math = @import("math");
const scene = @import("scene.zig");
const WorldTransform = @import("../entities/entities.zig").WorldTransform;
const AssetSet = @import("../assets/AssetSet.zig");
const sprites = @import("../renderer2d/sprite/sprites.zig");
const texts = @import("../renderer2d/text/texts.zig");

/// The box around everything `authored` draws: each sprite's quad as the renderer draws it — sized by
/// its art, turned and scaled by its transform — each tilemap's whole grid, empty cells included, and
/// each text's glyphs as they are written.
/// `empty` (`isEmpty`) for a scene that draws nothing. What it draws is loaded through `assets`; what
/// cannot be — a sprite its atlas lacks, a map that will not load — draws nothing and is left out, as
/// the renderer would leave it.
pub fn measureDrawnBounds(authored: *const scene.Scene, assets: *AssetSet) math.AABB2f {
    var bounds = math.AABB2f.empty;
    var drawn = authored.constQuery(&.{ .transform, .sprite });
    while (drawn.next()) |entity| {
        const quad = sprites.resolve(assets, entity.sprite.ref, entity.sprite.placeAt(WorldTransform.fromRoot(entity.transform.*))) catch continue;
        bounds = include(bounds, quad.transform.bounds());
    }
    var maps = authored.constQuery(&.{ .transform, .tilemap });
    while (maps.next()) |entity| {
        const map = assets.loadTilemap(entity.tilemap.map) catch continue;
        bounds = include(bounds, WorldTransform.fromRoot(entity.transform.*).grid(map.cell_size).bounds(map.width, map.height).bounds());
    }
    var written = authored.constQuery(&.{ .transform, .text });
    while (written.next()) |entity| {
        const font = assets.loadFont(entity.text.font) catch continue;
        const covered = texts.measureBounds(font, entity.text.string.text(), entity.text.placeAt(WorldTransform.fromRoot(entity.transform.*))) catch continue;
        if (covered) |rectangle| bounds = include(bounds, rectangle.bounds());
    }
    return bounds;
}

fn include(bounds: math.AABB2f, box: math.AABB2f) math.AABB2f {
    return bounds.extend(box.min).extend(box.max);
}

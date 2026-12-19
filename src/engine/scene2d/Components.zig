//! What an authored entity may hold: the engine's components, and no others. An entity is a uuid
//! plus at most one of each; a scene file is these, by these names. What a game declares of its own
//! is one of them, opaque here: `game`, the entity's game components as JSON (`scene.GameComponents`).
//!
//! A scene says what is there and the app says what it means: a coin is a transform, a sprite and a
//! body, and what touching it does is game code, which finds its coins by tag
//! (`asset_names.<scene>_entities`), as a prefab's instances (`findInstances`), or by a game component
//! of its own.
//!
//! Field order is the order components are written in a file, so it is the file's diff order too.

const asset = @import("asset");
const math = @import("math");
const storage = @import("../scene/storage/storage.zig");
const Tag = @import("../scene/tag.zig").Tag;
const sprites = @import("../renderer2d/sprite/sprites.zig");
const tilemaps = @import("../renderer2d/tilemap/tilemaps.zig");
const texts = @import("../renderer2d/text/texts.zig");
const shapes = @import("../renderer2d/shape/shapes.zig");
const lights = @import("../renderer2d/light/lights.zig");
const physics2d = @import("../physics2d/physics2d.zig");
const cameras = @import("../camera/cameras.zig");
const audio = @import("../audio/audio.zig");
const animations = @import("../animation/animations.zig");
const rigs = @import("../rig2d/rigs.zig");
const screen = @import("../renderer2d/screen/screen.zig");
const OverrideEntry = @import("OverrideEntry.zig");
const GameComponents = @import("../scene/GameComponents.zig");

comptime {
    // The build reads a 2D scene file's tags, and skips its override entries, by these keys without the
    // engine.
    @import("../scene/tags.zig").checkTagComponent(@This());
    const entry = asset.scene.override_component;
    if (!@hasField(@This(), entry) or @FieldType(@This(), entry) != OverrideEntry) {
        @compileError("the build skips override entries by \"" ++ entry ++ "\" (`asset.scene.override_component`), so that must be the `OverrideEntry` component");
    }
}

/// The entity's tag: what code finds it by, as a constant the build generates
/// (`asset_names.level_entities.player`), and what an editor lists it by. Every entity of a scene
/// has one (`findUntagged`), one entity's within its scene and never empty (`Tag`). A
/// prefab's root has none — its instances have their own — and each entity under it has one, its name
/// in the prefab, which the entities an instance makes of it do not carry.
tag: Tag,
/// The entity this one's `transform` is relative to — where it is placed, turned and scaled from,
/// depth included. Without one, its transform is relative to the world. Where it ends up is
/// `Hierarchy`'s to compute; nothing is stored but this uuid.
parent: asset.EntityUuid,
/// The prefab this entity is an instance of: every component it does not have itself is the prefab's
/// root's (`scene2d.resolve`), and the prefab's other entities have entities of the scene under it, made
/// when the scene is loaded. Its own components are its overrides.
prefab: asset.PrefabHandle,
/// Makes this an override entry: not an entity of its own, but the overrides of an entity an instance
/// makes from its prefab, applied when the scene is loaded (`OverrideEntry`).
override_entry: OverrideEntry,
/// Where it is: `z` is depth, farther is larger, and `Renderer2D` draws farthest first.
transform: math.Transform2D,
/// What it looks like: a sprite of an atlas or a whole texture, placed by the transform.
sprite: sprites.Sprite,
/// Which animator its sprite is animated by — an asset its kind shares — and whether it plays.
animation: animations.Animation,
/// Drawn as a jointed figure: its rig — bones with sprite parts on them — and the clip it plays from
/// its spawn, placed by the transform.
rig: rigs.Rig,
/// How it moves and collides, placed and turned by the transform.
body: physics2d.BodyDesc,
/// A grid of tiles drawn as one entity, its cells an asset.
tilemap: tilemaps.Tilemap,
/// What a tilemap's solid cells collide as. The renderer's component and physics' are two, so a map
/// can draw without colliding.
tilemap_collider: physics2d.tilemap.TilemapCollider,
/// Words it writes, in a font, placed by the transform: its position is the first line's baseline.
text: texts.Text,
/// A plain shape — a rectangle or a circle, filled or outlined — centered on the transform.
shape: shapes.Shape,
/// A light at its position — a point light, the one kind there is (`Light.kind`).
light: lights.Light,
/// A sound it plays from its position — its x and y — or, on the screen layer, heard unplaced.
source: audio.Source,
/// A view of the scene from where the transform puts it; the scene's settings name the one it starts
/// with (`Settings.camera`).
camera: cameras.SceneCamera,
/// Puts it and everything under it on the screen layer, its transform in points from an output's
/// corner — a HUD. What such an entity draws is its sprite, text and shape (`findSpace`).
screen_anchor: screen.ScreenAnchor,
/// What the game says it is: its game components, each a plain-data struct the game declares, kept
/// here as the JSON they are read as and read typed by the game's world (`World2D.With`). An instance's
/// own replace its prefab's one game component at a time.
game: GameComponents,

test "a shape of either kind, filled or outlined, is saved and read back as it was" {
    const std = @import("std");
    const Scene2D = @import("scene2d.zig").Scene2D;
    var authored: Scene2D = .init(std.testing.allocator);
    defer authored.deinit();
    const box = try asset.EntityUuid.parse("00000000-0000-4000-8000-000000000001");
    const ring = try asset.EntityUuid.parse("00000000-0000-4000-8000-000000000002");
    try authored.put(box, .{
        .tag = try .fromText("box"),
        .transform = .{ .position = .{ .x = 1, .y = 2, .z = 0 } },
        .shape = .{ .kind = .{ .rectangle = .{ .size = .{ .x = 2, .y = 0.5 } } }, .color = .{ .r = 0.25, .g = 0.5, .b = 1, .a = 0.75 }, .unlit = true },
    });
    try authored.put(ring, .{
        .tag = try .fromText("ring"),
        .transform = .{ .position = .{ .x = -1, .y = 0, .z = 0 } },
        .shape = .{ .kind = .{ .circle = .{ .radius = 3 } }, .outline = .{ .width = 0.125 } },
    });

    var written: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer written.deinit();
    try authored.save(&written.writer, null);
    var loaded = try Scene2D.parse(std.testing.allocator, written.written(), null);
    defer loaded.deinit();
    for ([_]asset.EntityUuid{ box, ring }) |uuid| {
        try std.testing.expect(storage.eql(Scene2D.Entity, authored.entity(uuid).?, loaded.entity(uuid).?));
    }
}

test "a source is saved and read back as it was, and one left at its defaults written as its sound alone" {
    const std = @import("std");
    const Scene2D = @import("scene2d.zig").Scene2D;
    var authored: Scene2D = .init(std.testing.allocator);
    defer authored.deinit();
    const brook = try asset.EntityUuid.parse("00000000-0000-4000-8000-000000000001");
    const bell = try asset.EntityUuid.parse("00000000-0000-4000-8000-000000000002");
    try authored.put(brook, .{
        .tag = try .fromText("brook"),
        .transform = .{ .position = .{ .x = 1, .y = 2, .z = 0 } },
        .source = .{ .sound = .fromInt(0x00000000_0000_4000_8000_0000000000c1), .volume = 0.25, .pitch = 0.5, .looping = true, .autoplay = false, .spatial = .{ .min_distance = 3, .max_distance = 12, .rolloff = .linear } },
    });
    try authored.put(bell, .{
        .tag = try .fromText("bell"),
        .transform = .{ .position = .{ .x = -1, .y = 0, .z = 0 } },
        .source = .{ .sound = .fromInt(0x00000000_0000_4000_8000_0000000000c2) },
    });

    var written: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer written.deinit();
    try authored.save(&written.writer, null);
    var loaded = try Scene2D.parse(std.testing.allocator, written.written(), null);
    defer loaded.deinit();
    for ([_]asset.EntityUuid{ brook, bell }) |uuid| {
        try std.testing.expect(storage.eql(Scene2D.Entity, authored.entity(uuid).?, loaded.entity(uuid).?));
    }
    // What a file omits is the source's default: one naming its sound alone plays it once, at once.
    const terse =
        \\{ "format": "egg9.scene2d", "version": 2, "entities": [ { "uuid": "00000000-0000-4000-8000-000000000001",
        \\  "components": { "tag": "bell", "transform": { "position": { "x": 0, "y": 0, "z": 0 } },
        \\    "source": { "sound": "00000000-0000-4000-8000-0000000000c2" } } } ] }
    ;
    var read = try Scene2D.parse(std.testing.allocator, terse, null);
    defer read.deinit();
    try std.testing.expectEqual(authored.constGet(bell, .source).?.*, read.constGet(brook, .source).?.*);
}

test "a sprite of either source is saved and read back as it was, and the old reference is refused" {
    const std = @import("std");
    const Scene2D = @import("scene2d.zig").Scene2D;
    var authored: Scene2D = .init(std.testing.allocator);
    defer authored.deinit();
    const flower = try asset.EntityUuid.parse("00000000-0000-4000-8000-000000000001");
    const photo = try asset.EntityUuid.parse("00000000-0000-4000-8000-000000000002");
    try authored.put(flower, .{
        .tag = try .fromText("flower"),
        .transform = .{ .position = .{ .x = 1, .y = 2, .z = 0 } },
        .sprite = .{ .source = .{ .atlas_sprite = .{ .atlas = .fromInt(0x00000000_0000_4000_8000_0000000000a1), .name = try .fromText("flower") } } },
    });
    try authored.put(photo, .{
        .tag = try .fromText("photo"),
        .transform = .{ .position = .{ .x = -1, .y = 0, .z = 0 } },
        .sprite = .{ .source = .{ .texture = .fromInt(0x00000000_0000_4000_8000_0000000000b1) }, .tint = .{ .r = 1, .g = 0.5, .b = 0.25, .a = 1 }, .unlit = true },
    });

    var written: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer written.deinit();
    try authored.save(&written.writer, null);
    var loaded = try Scene2D.parse(std.testing.allocator, written.written(), null);
    defer loaded.deinit();
    for ([_]asset.EntityUuid{ flower, photo }) |uuid| {
        try std.testing.expect(storage.eql(Scene2D.Entity, authored.entity(uuid).?, loaded.entity(uuid).?));
    }

    // A sprite saved as an atlas and a name with no source is refused where its source should be,
    // rather than read as some other sprite.
    const old =
        \\{ "format": "egg9.scene2d", "version": 2, "entities": [ { "uuid": "00000000-0000-4000-8000-000000000001",
        \\  "components": { "tag": "flower", "transform": { "position": { "x": 0, "y": 0, "z": 0 } },
        \\    "sprite": { "ref": { "atlas": "00000000-0000-4000-8000-0000000000a1", "name": "flower" } } } } ] }
    ;
    var diagnostics: storage.Diagnostics = .{};
    try std.testing.expectError(error.MissingField, Scene2D.parse(std.testing.allocator, old, &diagnostics));
    try std.testing.expectEqualStrings("components.sprite.source", diagnostics.path);
}

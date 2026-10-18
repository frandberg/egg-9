//! The game the editor is built for, its scene type, and the engine's components among the game's,
//! found by **type**, not by name — a game may call its transform `place`. The editor knows how to draw
//! and edit `engine.scene.Transform`, `engine.renderer2d.sprite.Sprite`, `engine.renderer2d.tilemap.Tilemap`,
//! `physics.BodyDesc`, `physics.tilemap.TilemapCollider` and `engine.scene.Name`; everything else a game
//! declares it edits by reflection.
//!
//! The editor's own, not `engine.scene`'s, where it was: a game names its own components, so only a
//! tool that hosts any game has to find them by type.

const std = @import("std");
const engine = @import("egg-9");
const application = @import("application");

/// The game this editor is built for: an app, which names the components its scenes hold. Checked
/// here, so a game the editor cannot host fails with a sentence naming what it lacks.
pub const Game = @import("game").Game;
comptime {
    application.validate(Game);
    if (!@hasDecl(Game, "Components") or @TypeOf(Game.Components) != type or @typeInfo(Game.Components) != .@"struct") {
        @compileError("the editor edits its game's scenes, so " ++ @typeName(Game) ++ " must declare `pub const Components`, a struct of the components its scenes hold");
    }
}
pub const Components = Game.Components;
pub const Scene = engine.scene.Scene(Components);
pub const Entity = Scene.Entity;
pub const EntityUuid = engine.asset.EntityUuid;

/// The engine components the editor knows how to draw and edit. Transform and sprite are required:
/// without them the editor has nothing to show. The rest are shown when the game has them.
pub const transform = componentOfType(Components, engine.scene.Transform) orelse
    @compileError("the game's Components need an engine.scene.Transform component");
pub const sprite = componentOfType(Components, engine.renderer2d.sprite.Sprite) orelse
    @compileError("the game's Components need an engine.renderer2d.sprite.Sprite component");
pub const body = componentOfType(Components, engine.physics.BodyDesc);
pub const name = componentOfType(Components, engine.scene.Name);
pub const tilemap = componentOfType(Components, engine.renderer2d.tilemap.Tilemap);
pub const tilemap_collider = componentOfType(Components, engine.physics.tilemap.TilemapCollider);

/// The field of `Of` whose type is `T`, or `null` if it has none. The first match, if a
/// game declares two of one type.
pub fn componentOfType(comptime Of: type, comptime T: type) ?std.meta.FieldEnum(Of) {
    const info = @typeInfo(Of).@"struct";
    inline for (info.field_names, info.field_types) |field_name, Field| {
        if (Field == T) return @field(std.meta.FieldEnum(Of), field_name);
    }
    return null;
}

test "a component is found by its type, whatever the game named it" {
    const Place = struct { x: f32 };
    const Label = struct { text: u8 };
    const Set = struct { label: Label, place: Place };
    try std.testing.expectEqual(std.meta.FieldEnum(Set).place, componentOfType(Set, Place).?);
    try std.testing.expectEqual(@as(?std.meta.FieldEnum(Set), null), componentOfType(Set, struct { y: f32 }));
}

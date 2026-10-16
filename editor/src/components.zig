//! The applet the editor is built for, its scene type, and the engine's components among the applet's,
//! found by **type**, not by name — an applet may call its transform `place`. The editor knows how to draw
//! and edit `engine.scene.Transform`, `engine.renderer2d.sprite.Sprite`, `engine.renderer2d.tilemap.Tilemap`,
//! `physics.BodyDesc`, `physics.tilemap.TilemapCollider` and `engine.scene.Name`; everything else an applet
//! declares it edits by reflection.
//!
//! The editor's own, not `engine.scene`'s, where it was: an applet names its own components, so only a
//! tool that hosts any applet has to find them by type.

const std = @import("std");
const engine = @import("egg-9");

/// The applet this editor is built for. Checked against the interface here, so an applet that cannot be
/// hosted fails with a sentence naming what it lacks.
pub const Applet = @import("applet");
comptime {
    engine.applet.validate(Applet);
}
pub const Components = Applet.Components;
pub const Scene = engine.scene.Scene(Components);
pub const Entity = Scene.Entity;
pub const EntityUuid = engine.scene.EntityUuid;

/// The engine components the editor knows how to draw and edit. Transform and sprite are required:
/// without them the editor has nothing to show. The rest are shown when the applet has them.
pub const transform = componentOfType(Components, engine.scene.Transform) orelse
    @compileError("the applet's Components need an engine.scene.Transform component");
pub const sprite = componentOfType(Components, engine.renderer2d.sprite.Sprite) orelse
    @compileError("the applet's Components need an engine.renderer2d.sprite.Sprite component");
pub const body = componentOfType(Components, engine.physics.BodyDesc);
pub const name = componentOfType(Components, engine.scene.Name);
pub const tilemap = componentOfType(Components, engine.renderer2d.tilemap.Tilemap);
pub const tilemap_collider = componentOfType(Components, engine.physics.tilemap.TilemapCollider);

/// The field of `Of` whose type is `T`, or `null` if it has none. The first match, if an
/// applet declares two of one type.
pub fn componentOfType(comptime Of: type, comptime T: type) ?std.meta.FieldEnum(Of) {
    const info = @typeInfo(Of).@"struct";
    inline for (info.field_names, info.field_types) |field_name, Field| {
        if (Field == T) return @field(std.meta.FieldEnum(Of), field_name);
    }
    return null;
}

test "a component is found by its type, whatever the applet named it" {
    const Place = struct { x: f32 };
    const Label = struct { text: u8 };
    const Set = struct { label: Label, place: Place };
    try std.testing.expectEqual(std.meta.FieldEnum(Set).place, componentOfType(Set, Place).?);
    try std.testing.expectEqual(@as(?std.meta.FieldEnum(Set), null), componentOfType(Set, struct { y: f32 }));
}

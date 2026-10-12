//! How the editor finds the engine's components among a game's: by **type**, not by name — a game may
//! call its transform `place`. The editor knows how to draw and edit `engine.scene.Transform`,
//! `engine.Sprite`, `engine.Tilemap`, `physics.BodyDesc` and `engine.scene.Name`; everything else a game
//! declares it edits by reflection.
//!
//! The editor's own, not `engine.scene`'s, where it was: a game names its own components, so only a
//! tool that hosts any game has to find them by type.

const std = @import("std");

/// The field of `Components` whose type is `T`, or `null` if the game has none. The first match, if a
/// game declares two of one type.
pub fn componentOfType(comptime Components: type, comptime T: type) ?std.meta.FieldEnum(Components) {
    const info = @typeInfo(Components).@"struct";
    inline for (info.field_names, info.field_types) |name, Field| {
        if (Field == T) return @field(std.meta.FieldEnum(Components), name);
    }
    return null;
}

test "a component is found by its type, whatever the game named it" {
    const Place = struct { x: f32 };
    const Label = struct { text: u8 };
    const Components = struct { label: Label, place: Place };
    try std.testing.expectEqual(std.meta.FieldEnum(Components).place, componentOfType(Components, Place).?);
    try std.testing.expectEqual(@as(?std.meta.FieldEnum(Components), null), componentOfType(Components, struct { y: f32 }));
}

//! What a scene needs loaded to be spawned: the assets its settings and its entities' components name,
//! each listed by the component that names it (`listAssets`), so what a sprite draws with is said once,
//! beside the sprite. What `SceneLoad` starts before a world is made, so that `World2D.init` waits for
//! nothing.

const std = @import("std");
const asset = @import("asset");
const scene = @import("scene2d.zig");

const Scene2D = scene.Scene2D;
const Components = scene.Components;

/// The components no spawned entity loads anything for: placed, tagged, simulated or lit as they are,
/// or — a prefab, an override entry — made whole when the scene is loaded, before anything spawns.
/// Every other component lists what it names (`listAssets`), which a check below holds to: a component
/// added to the scene's set is a compile error here until it says which it is.
const names_none = [_]Scene2D.Component{ .tag, .parent, .prefab, .override_entry, .transform, .body, .shape, .light, .camera, .screen_anchor };

comptime {
    for (@typeInfo(Components).@"struct".field_names) |name| {
        const Type = @FieldType(Components, name);
        const listed = std.mem.indexOfScalar(Scene2D.Component, &names_none, @field(Scene2D.Component, name)) != null;
        const lists = @typeInfo(Type) == .@"struct" and @hasDecl(Type, "listAssets");
        if (listed == lists) @compileError("scene component '" ++ name ++ "': give it a `listAssets` naming what spawning it loads, or add it to `names_none` in dependencies.zig");
    }
}

/// Every asset `of` names that spawning it loads, appended to `handles` — its backdrops' textures, each
/// sprite's atlas or texture, each text's font, each map, each animator — perhaps more than once.
/// A drawn map's atlas is known only once the map is read (`renderer2d.tilemap.listMapAssets`).
pub fn findAssets(allocator: std.mem.Allocator, of: *const Scene2D, handles: *std.ArrayList(asset.Handle)) std.mem.Allocator.Error!void {
    try of.settings.listAssets(allocator, handles);
    inline for (@typeInfo(Components).@"struct".field_names) |name| {
        if (comptime std.mem.indexOfScalar(Scene2D.Component, &names_none, @field(Scene2D.Component, name)) != null) continue;
        var entities = of.constQuery(&.{@field(Scene2D.Component, name)});
        while (entities.next()) |entity| try @field(entity, name).listAssets(allocator, handles);
    }
}

test "a scene's assets are its backdrops' and each component's, and nothing of what names none" {
    const allocator = std.testing.allocator;
    var level: Scene2D = .init(allocator);
    defer level.deinit();
    const backdrop: asset.TextureHandle = .fromInt(0x00000000_0000_4000_8000_0000000000b1);
    const atlas: asset.AtlasHandle = .fromInt(0x00000000_0000_4000_8000_0000000000a1);
    const photo: asset.TextureHandle = .fromInt(0x00000000_0000_4000_8000_0000000000b2);
    const font: asset.FontHandle = .fromInt(0x00000000_0000_4000_8000_0000000000f1);
    const drawn: asset.TilemapHandle = .fromInt(0x00000000_0000_4000_8000_0000000000c1);
    const collided: asset.TilemapHandle = .fromInt(0x00000000_0000_4000_8000_0000000000c2);
    const animator: asset.AnimatorHandle = .fromInt(0x00000000_0000_4000_8000_0000000000d1);
    level.settings.backdrops.append(.{ .texture = backdrop, .placement = .{} }) catch unreachable;
    try level.put(.fromInt(0x00000000_0000_4000_8000_000000000001), .{
        .sprite = .{ .source = .{ .atlas_sprite = .{ .atlas = atlas, .name = try .fromText("hero") } } },
        .animation = .{ .animator = animator },
        .body = .{ .collider = .{ .shape = .{ .circle = .{ .radius = 1 } } } },
    });
    try level.put(.fromInt(0x00000000_0000_4000_8000_000000000002), .{ .sprite = .{ .source = .{ .texture = photo } }, .light = .{} });
    try level.put(.fromInt(0x00000000_0000_4000_8000_000000000003), .{ .text = .{ .font = font, .string = try .fromText("hi") } });
    try level.put(.fromInt(0x00000000_0000_4000_8000_000000000004), .{ .tilemap = .{ .map = drawn }, .tilemap_collider = .{ .map = collided } });
    try level.put(.fromInt(0x00000000_0000_4000_8000_000000000005), .{ .shape = .{ .kind = .{ .circle = .{ .radius = 1 } } } });

    var handles: std.ArrayList(asset.Handle) = .empty;
    defer handles.deinit(allocator);
    try findAssets(allocator, &level, &handles);

    const expected = [_]asset.Handle{
        .{ .texture = backdrop },  .{ .atlas = atlas },   .{ .texture = photo },
        .{ .animator = animator }, .{ .tilemap = drawn }, .{ .tilemap = collided },
        .{ .font = font },
    };
    try std.testing.expectEqual(expected.len, handles.items.len);
    for (expected) |wanted| {
        for (handles.items) |handle| {
            if (std.meta.eql(handle, wanted)) break;
        } else return error.TestExpectedAsset;
    }
}

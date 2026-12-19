//! What a drag in the editor carries, by kind (`imgui.payload`): the Assets panel offers assets, the
//! Hierarchy entities, and the viewport, the Hierarchy and the inspector's fields accept them.
//!
//! **Shared, so in none of the three** (root `CLAUDE.md`, Structure): a drop target never imports the
//! panel a drag starts in.

/// An `engine.renderer2d.sprite.SpriteRef`: an atlas and a sprite in it.
pub const sprite = "EGG9_SPRITE";
/// An `asset.TextureHandle`: placed as a sprite of the whole texture, or set on a texture field — a
/// backdrop's, a sprite's.
pub const texture = "EGG9_TEXTURE";
/// An `asset.TilemapHandle`.
pub const tilemap = "EGG9_TILEMAP";
/// An `asset.PrefabHandle`.
pub const prefab = "EGG9_PREFAB";
/// An `asset.FontHandle`.
pub const font = "EGG9_FONT";
/// An `asset.AnimatorHandle`: dropped on an Animation's Animator only, since an animator alone makes no
/// entity.
pub const animator = "EGG9_ANIMATOR";
/// An `asset.MeshHandle`: placed in a 3D scene, or set on a mesh's Mesh.
pub const mesh = "EGG9_MESH";
/// An `asset.CollisionMeshHandle`: set on a body's mesh shape.
pub const collision_mesh = "EGG9_COLLISION_MESH";
/// An `asset.SoundHandle`: set on a source's Sound, since a sound alone makes no entity.
pub const sound = "EGG9_SOUND";
/// An `asset.RigHandle`: set on a rig field.
pub const rig = "EGG9_RIG";
/// An `asset.RigClipHandle`: set on a rig clip field.
pub const rig_clip = "EGG9_RIG_CLIP";
/// The entity a Hierarchy row's drag started on, an `asset.EntityUuid` — and with it the selection, when
/// the row was selected.
pub const entity = "EGG9_ENTITY";

const engine = @import("egg-9");
const imgui = @import("imgui_integration");
const document_file = @import("../document/document.zig");
const Format = @import("asset").scene.Format;
const RegistryIndex = @import("../assets/RegistryIndex.zig");

/// The asset dropped on the current target this frame, if one was — of any kind an entity of a scene of
/// `format` is made from. Inside `beginDragDropTarget`. The one reading of them, for every target that
/// makes an entity.
pub fn acceptAsset(comptime format: Format) ?document_file.Document(format).Asset {
    if (format == .scene3d) {
        if (imgui.payload.accept(engine.asset.MeshHandle, mesh)) |handle| return .{ .mesh = handle };
        return null;
    }
    if (imgui.payload.accept(engine.renderer2d.sprite.SpriteRef, sprite)) |ref| return .{ .sprite = ref };
    if (imgui.payload.accept(engine.asset.TextureHandle, texture)) |handle| return .{ .texture = handle };
    if (imgui.payload.accept(engine.asset.TilemapHandle, tilemap)) |map| return .{ .tilemap = map };
    if (imgui.payload.accept(engine.asset.PrefabHandle, prefab)) |handle| return .{ .prefab = handle };
    if (imgui.payload.accept(engine.asset.FontHandle, font)) |handle| return .{ .font = handle };
    return null;
}

/// What to tag an entity made from `asset`: its name in the registry, the sprite's, or what it is.
/// Points into `asset` or the registry index.
pub fn findLabel(comptime format: Format, asset: *const document_file.Document(format).Asset, registry_index: *const RegistryIndex) []const u8 {
    if (format == .scene3d) return switch (asset.*) {
        .mesh => |handle| if (RegistryIndex.find(RegistryIndex.Mesh, registry_index.meshes, handle)) |found| found.name else "mesh",
    };
    return switch (asset.*) {
        .sprite => |*ref| ref.name.text(),
        .texture => |handle| if (RegistryIndex.find(RegistryIndex.Texture, registry_index.textures, handle)) |found| found.name else "texture",
        .tilemap => |map| if (RegistryIndex.find(RegistryIndex.Tilemap, registry_index.tilemaps, map)) |found| found.name else "tilemap",
        .prefab => |handle| if (RegistryIndex.find(RegistryIndex.Prefab, registry_index.prefabs, handle)) |found| found.name else "prefab",
        .font => "text",
    };
}

test "a texture dropped is an entity drawing the whole texture, tagged after its name" {
    const std = @import("std");
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var empty = engine.scene2d.Scene2D.init(std.testing.allocator);
    defer empty.deinit();
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try empty.save(&out.writer, null);
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "level.json", .data = out.written() });
    const path = try std.fs.path.join(std.testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path, "level.json" });
    defer std.testing.allocator.free(path);
    var registry_index = try RegistryIndex.parse(std.testing.allocator, ".",
        \\[{"name": "butterfly", "uuid": "00000000-0000-4000-8000-0000000000b1", "source_path": "butterfly.jpg", "metadata": {"texture": {}}}]
    );
    defer registry_index.deinit();
    var status: @import("Status.zig") = .{};
    var document: document_file.Document(.scene2d) = undefined;
    try document.init(std.testing.allocator, std.testing.io, undefined, undefined, &registry_index, "registry.json", &status, path, .scene);
    defer document.deinit();

    const butterfly: engine.asset.TextureHandle = .fromInt(0x00000000_0000_4000_8000_0000000000b1);
    const dropped: document_file.Document(.scene2d).Asset = .{ .texture = butterfly };
    try document.addAsset(dropped, findLabel(.scene2d, &dropped, &registry_index), .{ .position = .{ .x = 1, .y = 2, .z = 0 } }, null);
    const placed = document.selection.primary.?;
    try std.testing.expectEqualStrings("butterfly", document.scene.get(placed, .tag).?.text());
    try std.testing.expect(document.scene.get(placed, .sprite).?.source.texture.eql(butterfly));
}

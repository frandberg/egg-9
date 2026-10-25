//! What a drag in the editor carries, by kind (`imgui.payload`): the Assets panel offers assets, the
//! Hierarchy entities, and the viewport, the Hierarchy and the inspector's fields accept them.
//!
//! **Shared, so in none of the three** (root `CLAUDE.md`, Structure): a drop target never imports the
//! panel a drag starts in.

/// An `engine.renderer2d.sprite.SpriteRef`: an atlas and a sprite in it.
pub const sprite = "EGG9_SPRITE";
/// An `asset.TilemapHandle`.
pub const tilemap = "EGG9_TILEMAP";
/// An `asset.PrefabHandle`.
pub const prefab = "EGG9_PREFAB";
/// An `asset.FontHandle`.
pub const font = "EGG9_FONT";
/// An `asset.AnimatorHandle`: dropped on an Animation's Animator only, since an animator alone makes no
/// entity.
pub const animator = "EGG9_ANIMATOR";
/// The entity a Hierarchy row's drag started on, an `asset.EntityUuid` — and with it the selection, when
/// the row was selected.
pub const entity = "EGG9_ENTITY";

const engine = @import("egg-9");
const imgui = @import("imgui_integration");
const Document = @import("../document/Document.zig");
const RegistryIndex = @import("../assets/RegistryIndex.zig");

/// The asset dropped on the current target this frame, if one was — of any kind an entity is made from.
/// Inside `beginDragDropTarget`. The one reading of them, for every target that makes an entity.
pub fn acceptAsset() ?Document.Asset {
    if (imgui.payload.accept(engine.renderer2d.sprite.SpriteRef, sprite)) |ref| return .{ .sprite = ref };
    if (imgui.payload.accept(engine.asset.TilemapHandle, tilemap)) |map| return .{ .tilemap = map };
    if (imgui.payload.accept(engine.asset.PrefabHandle, prefab)) |handle| return .{ .prefab = handle };
    if (imgui.payload.accept(engine.asset.FontHandle, font)) |handle| return .{ .font = handle };
    return null;
}

/// What to tag an entity made from `asset`: its name in the registry, the sprite's, or what it is.
/// Points into `asset` or the registry index.
pub fn findLabel(asset: *const Document.Asset, registry_index: *const RegistryIndex) []const u8 {
    return switch (asset.*) {
        .sprite => |*ref| ref.name.text(),
        .tilemap => |map| if (RegistryIndex.find(RegistryIndex.Tilemap, registry_index.tilemaps, map)) |found| found.name else "tilemap",
        .prefab => |handle| if (RegistryIndex.find(RegistryIndex.Prefab, registry_index.prefabs, handle)) |found| found.name else "prefab",
        .font => "text",
    };
}

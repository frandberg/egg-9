//! What a drag in the editor carries, by kind (`imgui.payload`): the Assets panel offers them, and the
//! viewport and the inspector's fields accept them.
//!
//! **Shared, so in none of the three** (root `CLAUDE.md`, Structure): the kinds were the Assets
//! panel's, and both drop targets imported the panel for these two names.

/// An `engine.renderer2d.sprite.SpriteRef`: an atlas and a sprite in it.
pub const sprite = "EGG9_SPRITE";
/// An `asset.TilemapHandle`.
pub const tilemap = "EGG9_TILEMAP";
/// An `asset.PrefabHandle`.
pub const prefab = "EGG9_PREFAB";
/// An `asset.FontHandle`.
pub const font = "EGG9_FONT";

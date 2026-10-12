//! Changing what a loaded asset holds — an editor's tile brush, one day a hot reload — as opposed to
//! loading and reading it (`Assets`).
//!
//! **A separate interface, handed to apps only.** `replaceTilemap` sat on `Assets`, and `Assets` is
//! what a hosted game is handed (`engine.game.Services`): any game could then rewrite a map its host
//! and every other owner were drawing, through a counted, shared resource it held no special claim on.
//! An app reaches this through `RuntimeContext.assetEdits()`; a game never sees one unless its host
//! hands it over on purpose.
//!
//! Implemented by the runtime's asset manager (`Manager.assetEdits()`), like `Assets`.

const asset = @import("asset");

const AssetEdits = @This();

ctx: *anyopaque,
vtab: *const VTab,

/// Make a loaded tilemap hold `map` instead. Checked as a loaded file is, and copied. The pointer
/// `Assets.tilemap` returns stays the same and shows the new cells; anything read out of it before is
/// gone. On error the old map stays. Neither takes nor drops a reference. `error.AssetNotLoaded` if it
/// is not loaded.
pub fn replaceTilemap(self: AssetEdits, handle: asset.TilemapHandle, map: *const asset.tilemap) !void {
    return self.vtab.replaceTilemap(self.ctx, handle, map);
}

pub const VTab = struct {
    replaceTilemap: *const fn (*anyopaque, asset.TilemapHandle, *const asset.tilemap) anyerror!void,
};

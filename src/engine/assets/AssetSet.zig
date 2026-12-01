//! The assets one owner has loaded — any kind, one reference each however often it is loaded through
//! the set, all given back in `deinit`.
//!
//! `Assets` counts loads, so every load must be balanced by exactly one unload, and an extra unload
//! frees an asset another owner is still using — the count cannot tell owners apart. A set keeps that
//! balance for its owner, which can then load whatever a scene names without a load-once check of its
//! own:
//! - **A reference is recorded only once its load succeeded**: one whose load fails is given back at
//!   once, so a later call — once every other owner has given its own back — tries again.
//! - **The getters (`texture`, `atlas`, `font`, `tilemap`) answer for what this set holds, never for
//!   what is loaded.** What another owner loaded can be unloaded under you; `null` means this set has
//!   not loaded it.
//!
//! Turning a sprite's name into a quad through a set is `renderer2d.sprite`'s.

const std = @import("std");
const core = @import("core");
const asset = @import("asset");

const AssetSet = @This();

allocator: std.mem.Allocator,
assets: core.Assets,
held: std.ArrayList(asset.Handle) = .empty,

pub fn init(allocator: std.mem.Allocator, assets: core.Assets) AssetSet {
    return .{ .allocator = allocator, .assets = assets };
}

/// Every reference this set took, given back.
pub fn deinit(self: *AssetSet) void {
    for (self.held.items) |handle| self.assets.unload(handle);
    self.held.deinit(self.allocator);
}

/// Whether this set holds a reference to `handle` — not whether it is loaded.
pub fn holds(self: *const AssetSet, handle: asset.Handle) bool {
    for (self.held.items) |held| if (std.meta.eql(held, handle)) return true;
    return false;
}

/// The texture, loading it and waiting until it is resident if this set has not. Blocking, which is
/// right for startup and a level load; something loading *while* it renders calls
/// `Assets.loadTexture` itself and polls.
///
/// Fails with the load's own error, recording nothing, or `error.AssetNotLoaded` if the asset is
/// still not there after the wait. The other `load*` calls fail alike.
pub fn loadTexture(self: *AssetSet, handle: asset.TextureHandle) core.Assets.Error!core.Assets.Texture {
    try self.take(.{ .texture = handle });
    return self.assets.texture(handle) orelse error.AssetNotLoaded;
}

/// The atlas, loading it and waiting for its page if this set has not.
pub fn loadAtlas(self: *AssetSet, handle: asset.AtlasHandle) core.Assets.Error!core.Assets.Atlas {
    try self.take(.{ .atlas = handle });
    return self.assets.atlas(handle) orelse error.AssetNotLoaded;
}

/// The tilemap, loading it if this set has not. Headless: a tilemap is data.
pub fn loadTilemap(self: *AssetSet, handle: asset.TilemapHandle) core.Assets.Error!*const asset.Tilemap {
    try self.take(.{ .tilemap = handle });
    return self.assets.tilemap(handle) orelse error.AssetNotLoaded;
}

/// The font, loading it and waiting for its page if this set has not.
pub fn loadFont(self: *AssetSet, handle: asset.FontHandle) core.Assets.Error!core.Assets.Font {
    try self.take(.{ .font = handle });
    return self.assets.font(handle) orelse error.AssetNotLoaded;
}

/// The texture if this set holds it, else `null` — whoever else may have it loaded.
pub fn texture(self: *const AssetSet, handle: asset.TextureHandle) ?core.Assets.Texture {
    if (!self.holds(.{ .texture = handle })) return null;
    return self.assets.texture(handle);
}

/// The atlas if this set holds it, else `null`.
pub fn atlas(self: *const AssetSet, handle: asset.AtlasHandle) ?core.Assets.Atlas {
    if (!self.holds(.{ .atlas = handle })) return null;
    return self.assets.atlas(handle);
}

/// The font if this set holds it, else `null`.
pub fn font(self: *const AssetSet, handle: asset.FontHandle) ?core.Assets.Font {
    if (!self.holds(.{ .font = handle })) return null;
    return self.assets.font(handle);
}

/// The tilemap if this set holds it, else `null`.
pub fn tilemap(self: *const AssetSet, handle: asset.TilemapHandle) ?*const asset.Tilemap {
    if (!self.holds(.{ .tilemap = handle })) return null;
    return self.assets.tilemap(handle);
}

/// Load `handle` and wait for it unless this set already holds it, recording the reference only once
/// the load succeeded, and giving it back when it failed.
fn take(self: *AssetSet, handle: asset.Handle) !void {
    if (self.holds(handle)) return;
    // Room first, so that recording the reference cannot fail once it has been taken.
    try self.held.ensureUnusedCapacity(self.allocator, 1);
    switch (handle) {
        .texture => |texture_handle| try self.assets.loadTexture(texture_handle),
        .atlas => |atlas_handle| try self.assets.loadAtlas(atlas_handle),
        .tilemap => |tilemap_handle| try self.assets.loadTilemap(tilemap_handle),
        .shader => |shader_handle| try self.assets.loadShader(shader_handle),
        .scene => |scene_handle| try self.assets.loadScene(scene_handle),
        .prefab => |prefab_handle| try self.assets.loadPrefab(prefab_handle),
        .font => |font_handle| try self.assets.loadFont(font_handle),
        .animator => |animator_handle| try self.assets.loadAnimator(animator_handle),
    }
    // Only from here is there a reference of this set's to give back.
    errdefer self.assets.unload(handle);
    try self.assets.wait(handle);
    // Recorded last, so a failed load is not on the list and a later one retries it.
    self.held.appendAssumeCapacity(handle);
}

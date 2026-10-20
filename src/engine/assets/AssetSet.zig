//! The assets one owner has loaded — one reference each, of any kind, however often it is loaded
//! through the set, given back together in `deinit`. Ownership and nothing else: it also turned sprite
//! names into quads once, which made the set import the renderer; that is `engine.renderer2d.sprite`'s now
//! (`renderer2d/sprite/sprites.zig`), built on this.
//!
//! **Ownership is the point.** `Assets` counts loads (`src/core/CLAUDE.md`), so every load must be
//! balanced by exactly one unload — an extra one frees an asset another owner is still using, since the
//! count cannot tell owners apart. An owner that loads what a scene names would otherwise keep that
//! list by hand, with a load-once check in front of every load; this is the list.
//!
//! **One set for every kind.** It was `AtlasSet` for atlases and `TilemapSet` for tilemaps — the same
//! list twice — while an owner of background textures counted them by hand, a third copy with its own
//! errdefer. The rules are the kind-independent ones the count imposes, so they are written once:
//! - **A reference is recorded only once its load succeeded**, and given back on a later failure only
//!   then. Unloading after a failed load would give back *another owner's* reference — the editor's,
//!   while it hosts a game — and free an asset still in use.
//! - **The getters answer for what this set holds, never for what is loaded.** A map a hosted game
//!   loaded is gone when the game unloads it, so "is it loaded?" says nothing about whether this owner
//!   may rely on it; the editor's own check once made exactly that mistake.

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
/// right for startup and a level load; something loading *while* it renders would call
/// `Assets.loadTexture` itself and poll.
pub fn loadTexture(self: *AssetSet, handle: asset.TextureHandle) !core.Assets.Texture {
    try self.take(.{ .texture = handle });
    return self.assets.texture(handle) orelse error.AssetNotLoaded;
}

/// The atlas, loading it and waiting for its page if this set has not.
pub fn loadAtlas(self: *AssetSet, handle: asset.AtlasHandle) !core.Assets.Atlas {
    try self.take(.{ .atlas = handle });
    return self.assets.atlas(handle) orelse error.AssetNotLoaded;
}

/// The tilemap, loading it if this set has not. Headless: a tilemap is data.
pub fn loadTilemap(self: *AssetSet, handle: asset.TilemapHandle) !*const asset.Tilemap {
    try self.take(.{ .tilemap = handle });
    return self.assets.tilemap(handle) orelse error.AssetNotLoaded;
}

/// The font, loading it and waiting for its page if this set has not.
pub fn loadFont(self: *AssetSet, handle: asset.FontHandle) !core.Assets.Font {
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
/// the load succeeded.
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
    }
    // Only from here is there a reference of this set's to give back.
    errdefer self.assets.unload(handle);
    try self.assets.waitUntilResident(handle);
    // Recorded last, so a failed load is not on the list and a later one retries it.
    self.held.appendAssumeCapacity(handle);
}

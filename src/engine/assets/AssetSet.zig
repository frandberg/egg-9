//! The assets one owner has loaded — any kind, one reference each however often it is loaded through
//! the set, all given back in `deinit`.
//!
//! `Assets` counts loads, so every load must be balanced by exactly one unload, and an extra unload
//! frees an asset another owner is still using — the count cannot tell owners apart. A set keeps that
//! balance for its owner, which can then load whatever a scene names without a load-once check of its
//! own:
//! - **A reference is recorded only once its load succeeded**: one whose load fails is given back at
//!   once, so a later call — once every other owner has given its own back — tries again. A load
//!   `start`ed without waiting is recorded at once, its failure `status`'s to report, and given back
//!   in `deinit` with the rest.
//! - **The getters (`texture`, `atlas`, `font`, `mesh`, `collisionMesh`, `tilemap`, `rig`, `rigClip`, `sound`) answer for what this set holds, never for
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
held: std.ArrayList(Held) = .empty,

/// A reference this set took, and whether its load has been waited for: a blocking load's has, a
/// started one's not until a blocking load of it waits.
const Held = struct {
    handle: asset.Handle,
    waited: bool,
};

pub fn init(allocator: std.mem.Allocator, assets: core.Assets) AssetSet {
    return .{ .allocator = allocator, .assets = assets };
}

/// Every reference this set took, given back.
pub fn deinit(self: *AssetSet) void {
    for (self.held.items) |held| self.assets.unload(held.handle);
    self.held.deinit(self.allocator);
}

/// Whether this set holds a reference to `handle` — not whether it is loaded.
pub fn holds(self: *const AssetSet, handle: asset.Handle) bool {
    return self.find(handle) != null;
}

fn find(self: *const AssetSet, handle: asset.Handle) ?*Held {
    for (self.held.items) |*held| if (std.meta.eql(held.handle, handle)) return held;
    return null;
}

/// Start loading `handle` unless this set holds it, without waiting: the reference is this set's from
/// here, given back in `deinit`, and how its load goes is `status`'s to say — for loading while the
/// app runs, where a blocking `load*` would stall a frame. A later blocking `load*` of it waits for it.
/// Fails as `Assets`' loads do when the load is refused at once, recording nothing.
pub fn start(self: *AssetSet, handle: asset.Handle) core.Assets.Error!void {
    if (self.holds(handle)) return;
    try self.held.ensureUnusedCapacity(self.allocator, 1);
    try self.load(handle);
    self.held.appendAssumeCapacity(.{ .handle = handle, .waited = false });
}

/// Where this set's loads are, all together: the error of one that failed, else `.loading` while any
/// is still loading, else `.ready`. Never waits.
pub fn status(self: *const AssetSet) core.Assets.Error!core.Assets.Status {
    var loading = false;
    for (self.held.items) |held| {
        if (held.waited) continue;
        if (try self.assets.status(held.handle) == .loading) loading = true;
    }
    return if (loading) .loading else .ready;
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

/// The rig, loading it if this set has not. Headless: a rig is data. The atlases its parts name are
/// this set's to load as well, by whoever draws it.
pub fn loadRig(self: *AssetSet, handle: asset.RigHandle) core.Assets.Error!*const asset.Rig {
    try self.take(.{ .rig = handle });
    return self.assets.rig(handle) orelse error.AssetNotLoaded;
}

/// The rig clip, loading it if this set has not. Headless, as a rig is. Its rig is not loaded with it.
pub fn loadRigClip(self: *AssetSet, handle: asset.RigClipHandle) core.Assets.Error!*const asset.RigClip {
    try self.take(.{ .rig_clip = handle });
    return self.assets.rigClip(handle) orelse error.AssetNotLoaded;
}

/// The font, loading it and waiting for its page if this set has not.
pub fn loadFont(self: *AssetSet, handle: asset.FontHandle) core.Assets.Error!core.Assets.Font {
    try self.take(.{ .font = handle });
    return self.assets.font(handle) orelse error.AssetNotLoaded;
}

/// The mesh, loading it and waiting for its buffers and textures if this set has not.
pub fn loadMesh(self: *AssetSet, handle: asset.MeshHandle) core.Assets.Error!core.Assets.Mesh {
    try self.take(.{ .mesh = handle });
    return self.assets.mesh(handle) orelse error.AssetNotLoaded;
}

/// The collision mesh, loading it if this set has not. Headless: a collision mesh is data.
pub fn loadCollisionMesh(self: *AssetSet, handle: asset.CollisionMeshHandle) core.Assets.Error!core.Assets.CollisionMesh {
    try self.take(.{ .collision_mesh = handle });
    return self.assets.collisionMesh(handle) orelse error.AssetNotLoaded;
}

/// The sound, loading it and waiting until it is made if this set has not. Needs audio
/// (`error.AssetNeedsAudio`).
pub fn loadSound(self: *AssetSet, handle: asset.SoundHandle) core.Assets.Error!core.Assets.Sound {
    try self.take(.{ .sound = handle });
    return self.assets.sound(handle) orelse error.AssetNotLoaded;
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

/// The mesh if this set holds it, else `null`.
pub fn mesh(self: *const AssetSet, handle: asset.MeshHandle) ?core.Assets.Mesh {
    if (!self.holds(.{ .mesh = handle })) return null;
    return self.assets.mesh(handle);
}

/// The collision mesh if this set holds it, else `null`.
pub fn collisionMesh(self: *const AssetSet, handle: asset.CollisionMeshHandle) ?core.Assets.CollisionMesh {
    if (!self.holds(.{ .collision_mesh = handle })) return null;
    return self.assets.collisionMesh(handle);
}

/// The sound if this set holds it, else `null`.
pub fn sound(self: *const AssetSet, handle: asset.SoundHandle) ?core.Assets.Sound {
    if (!self.holds(.{ .sound = handle })) return null;
    return self.assets.sound(handle);
}

/// The tilemap if this set holds it, else `null`.
pub fn tilemap(self: *const AssetSet, handle: asset.TilemapHandle) ?*const asset.Tilemap {
    if (!self.holds(.{ .tilemap = handle })) return null;
    return self.assets.tilemap(handle);
}

/// The rig if this set holds it, else `null`.
pub fn rig(self: *const AssetSet, handle: asset.RigHandle) ?*const asset.Rig {
    if (!self.holds(.{ .rig = handle })) return null;
    return self.assets.rig(handle);
}

/// The rig clip if this set holds it, else `null`.
pub fn rigClip(self: *const AssetSet, handle: asset.RigClipHandle) ?*const asset.RigClip {
    if (!self.holds(.{ .rig_clip = handle })) return null;
    return self.assets.rigClip(handle);
}

/// Load `handle` and wait for it unless this set already holds it, recording the reference only once
/// the load succeeded, and giving it back when it failed. One started and held is waited for.
fn take(self: *AssetSet, handle: asset.Handle) !void {
    if (self.find(handle)) |held| {
        if (held.waited) return;
        try self.assets.wait(handle);
        held.waited = true;
        return;
    }
    // Room first, so that recording the reference cannot fail once it has been taken.
    try self.held.ensureUnusedCapacity(self.allocator, 1);
    try self.load(handle);
    // Only from here is there a reference of this set's to give back.
    errdefer self.assets.unload(handle);
    try self.assets.wait(handle);
    // Recorded last, so a failed load is not on the list and a later one retries it.
    self.held.appendAssumeCapacity(.{ .handle = handle, .waited = true });
}

/// `handle`'s load, by its kind.
fn load(self: *AssetSet, handle: asset.Handle) core.Assets.Error!void {
    switch (handle) {
        .texture => |texture_handle| try self.assets.loadTexture(texture_handle),
        .atlas => |atlas_handle| try self.assets.loadAtlas(atlas_handle),
        .tilemap => |tilemap_handle| try self.assets.loadTilemap(tilemap_handle),
        .shader => |shader_handle| try self.assets.loadShader(shader_handle),
        .scene => |scene_handle| try self.assets.loadScene(scene_handle),
        .prefab => |prefab_handle| try self.assets.loadPrefab(prefab_handle),
        .font => |font_handle| try self.assets.loadFont(font_handle),
        .animator => |animator_handle| try self.assets.loadAnimator(animator_handle),
        .mesh => |mesh_handle| try self.assets.loadMesh(mesh_handle),
        .collision_mesh => |collision_mesh_handle| try self.assets.loadCollisionMesh(collision_mesh_handle),
        .sound => |sound_handle| try self.assets.loadSound(sound_handle),
        .rig => |rig_handle| try self.assets.loadRig(rig_handle),
        .rig_clip => |rig_clip_handle| try self.assets.loadRigClip(rig_clip_handle),
    }
}

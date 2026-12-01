//! The asset service an app is handed (`application.Context.assets`), by the runtime or by whatever
//! else runs it. A fat pointer: the runtime's asset manager implements it, and a host may hand what it
//! runs one of its own, answering some assets itself and forwarding the rest to the runtime's.
//!
//! **Loading and access are separate.** The `load*` calls are where the cost and the failure live —
//! a decode, a GPU upload, a missing file. The accessors (`texture`, `atlas`, `shaderCode`, …) never
//! load and never fail; they return `null` while the asset isn't resident, so they are safe to call
//! every frame. Hold the *asset* handle and resolve it each time you use it, rather than holding what
//! it resolves to. Substitute a placeholder of your own on `null`: there is no engine-provided one.
//!
//! **Loads are counted.** The first load does the work; each later one takes another reference and
//! returns at once; each `unload` drops one, and the asset is freed when the last goes. So two owners
//! that know nothing of each other — an editor and the game it hosts — can hold one atlas, and either
//! may finish first. The rule that comes with it: **balance every load with exactly one unload**, and
//! never unload what you did not load, because the count cannot tell owners apart and an extra unload
//! frees an asset someone else is still using.
//!
//! **Textures, atlases and fonts need a GPU.** Without one their loads fail with `error.NeedsGpu` and
//! their accessors return `null`. Shaders, scenes, tilemaps, prefabs and animators load without one.
//!
//! **Every kind is found and kept here, and decoded here when its types are below the engine.** A
//! texture, an atlas, a font and a tilemap come back decoded; a scene, a prefab and an animator come
//! back as their file's bytes, because what their fields are — the engine's components, its animators'
//! states — is the engine's, which this service cannot name. The engine parses them (`engine.scene.load`), as a shader's code is the
//! device's to compile.
//!
//! **What is loaded is replaced only by a reload**, which an app asks for by declaring
//! `reload_assets` and sees through `revision`: a build changes an artifact, the runtime reads it
//! again, and the revision moves. Otherwise a loaded asset never changes while it is loaded.

const asset = @import("asset");
const Gpu = @import("../gpu/gpu.zig");

const Handle = asset.Handle;
const TextureHandle = asset.TextureHandle;
const ShaderHandle = asset.ShaderHandle;
const AtlasHandle = asset.AtlasHandle;
const SceneHandle = asset.SceneHandle;
const TilemapHandle = asset.TilemapHandle;
pub const Atlas = @import("Atlas.zig");
pub const Font = @import("Font.zig");
pub const Texture = @import("Texture.zig");

const boundary = @import("../boundary/boundary.zig");

const Assets = @This();

/// What a load can fail with: the asset's own errors, reading its file, decoding it, and the device's
/// for those that upload. One set, so an error crosses a binary boundary by name (`core.boundary`).
pub const Error = Gpu.Context.Error || error{
    AssetNotFound,
    AssetNotLoaded,
    NeedsGpu,
    /// `openRoot` while an asset is loaded.
    AssetsStillLoaded,
    /// `openRoot` on a root whose manifest cannot be read, or is not a manifest.
    AssetManifestUnreadable,
    AssetManifestInvalid,
    InvalidShaderArtifact,
    AtlasLayoutInvalid,
    AtlasLayoutUnreadable,
    FontLayoutInvalid,
    FontLayoutUnreadable,
    TilemapInvalid,
    NormalPageSizeMismatch,
    FileNotFound,
    AccessDenied,
    PermissionDenied,
    IsDir,
    NotDir,
    NameTooLong,
    BadPathName,
    FileTooBig,
    StreamTooLong,
    EndOfStream,
    InputOutput,
    ReadFailed,
    InvalidData,
    Unsupported,
};

ctx: *anyopaque,
vtab: *const VTab,

/// Decodes and uploads a texture on the first load; a later load takes another reference and
/// returns at once. Balance each with one `unload`.
///
/// Staging only: the copy runs on the transfer queue, independently of frames, and the
/// texture is **not** resident when this returns. `texture` keeps returning `null` until the
/// GPU finishes the copy, which is what callers substitute a placeholder for.
///
/// Use `waitUntilResident` where blocking is acceptable (startup), or poll `texture` every
/// frame where it is not. `error.NeedsGpu` in an app without a GPU.
pub fn loadTexture(self: Assets, handle: TextureHandle) Error!void {
    return self.vtab.loadTexture(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// Submit staged uploads and block until `handle`'s copy has completed. Takes the kind-tagged
/// handle because an atlas has a page to wait on too, and a shader has nothing to wait on.
///
/// For load-time paths only. A system that runs every frame should poll `texture` and draw
/// a placeholder while it is `null`, rather than stalling on the GPU.
pub fn waitUntilResident(self: Assets, handle: Handle) Error!void {
    return self.vtab.waitUntilResident(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// Reads an atlas's layout and uploads its page image. Counted, like `loadTexture`.
///
/// An atlas owns its page rather than referencing a separate texture asset, so this is the
/// only call needed — and the page is subject to the same residency rule as any texture:
/// `atlas` keeps returning `null` until the transfer queue has finished the copy.
/// `error.NeedsGpu` in an app without a GPU.
pub fn loadAtlas(self: Assets, handle: AtlasHandle) Error!void {
    return self.vtab.loadAtlas(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// The loaded atlas, or `null` until its page is resident. Never loads, never fails.
///
/// The returned view borrows the manager's layout, so it stays valid until the atlas is
/// unloaded or reloaded (`revision`). Resolve it per use rather than holding it.
pub fn atlas(self: Assets, handle: AtlasHandle) ?Atlas {
    return self.vtab.atlas(self.ctx, handle);
}

/// Reads a font's layout and uploads its distance-field page. Counted, like `loadTexture`; the page
/// is subject to the same residency rule, so `font` returns `null` until its copy is done. A font owns
/// its page, as an atlas does. `error.NeedsGpu` in an app without a GPU.
pub fn loadFont(self: Assets, handle: asset.FontHandle) Error!void {
    return self.vtab.loadFont(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// The loaded font, or `null` until its page is resident. Never loads, never fails. Borrows the
/// manager's layout, valid until the font is unloaded or reloaded (`revision`) — resolve it per use,
/// as an atlas.
pub fn font(self: Assets, handle: asset.FontHandle) ?Font {
    return self.vtab.font(self.ctx, handle);
}

/// Reads a shader's SPIR-V. Counted, like `loadTexture`. Works without a GPU — it touches no GPU.
pub fn loadShader(self: Assets, handle: ShaderHandle) Error!void {
    return self.vtab.loadShader(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// The loaded texture, or `null` until it is resident — not loaded, or its copy not finished. Never
/// loads, never fails — safe to call every frame. Valid until the texture is unloaded or reloaded
/// (`revision`).
pub fn texture(self: Assets, handle: TextureHandle) ?Texture {
    return self.vtab.texture(self.ctx, handle);
}

/// The SPIR-V for a loaded shader, or `null` if it isn't loaded. The slice stays valid
/// until the asset is unloaded, so it may be held across pipeline creation.
pub fn shaderCode(self: Assets, handle: ShaderHandle) ?Gpu.Pipeline.ShaderCode {
    return self.vtab.shaderCode(self.ctx, handle);
}

/// Reads a scene file. Counted, like `loadTexture`, and works without a GPU — it touches none.
///
/// Bytes only, because the components a scene holds are the engine's: `engine.scene.load` loads,
/// parses and runs a scene, and `engine.scene.Scene.parse` reads the bytes into its data alone.
pub fn loadScene(self: Assets, handle: SceneHandle) Error!void {
    return self.vtab.loadScene(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// A loaded scene file's bytes, or `null` if it isn't loaded. Never loads and never fails.
/// Valid until the asset is unloaded; `Scene.parse` copies everything it needs, so an app can
/// unload straight after parsing.
///
/// Bytes rather than a reader: an accessor that may be called any number of times must not
/// hand out a shared, stateful cursor. Wrap them in `std.Io.Reader.fixed`, or call
/// `Scene.parse`.
pub fn sceneBytes(self: Assets, handle: SceneHandle) ?[]const u8 {
    return self.vtab.sceneBytes(self.ctx, handle);
}

/// Reads and parses a tilemap file. Counted, like `loadTexture`, and works without a GPU — it
/// touches none.
///
/// The tileset atlas it names is not loaded with it: whatever draws the map loads that, and owns
/// its lifetime.
pub fn loadTilemap(self: Assets, handle: TilemapHandle) Error!void {
    return self.vtab.loadTilemap(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// A loaded tilemap, or `null` if it isn't loaded. Never loads and never fails. The pointer is valid
/// until the asset is unloaded; what it holds changes only on a reload (`revision`).
///
/// Parsed, unlike a scene's bytes, because the format is `asset`'s own and the build has already
/// validated it.
pub fn tilemap(self: Assets, handle: TilemapHandle) ?*const asset.Tilemap {
    return self.vtab.tilemap(self.ctx, handle);
}

/// Reads a prefab file — a scene file of definitions. Counted, like `loadScene`, and works without a
/// GPU. Bytes only, as a scene's: `engine.scene` parses them.
pub fn loadPrefab(self: Assets, handle: asset.PrefabHandle) Error!void {
    return self.vtab.loadPrefab(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// A loaded prefab file's bytes, or `null` if it isn't loaded. Never loads and never fails. Valid
/// until the asset is unloaded.
pub fn prefabBytes(self: Assets, handle: asset.PrefabHandle) ?[]const u8 {
    return self.vtab.prefabBytes(self.ctx, handle);
}

/// Reads an animator file. Counted, like `loadScene`, and works without a GPU. Bytes only, as a
/// scene's: `engine.scene` parses them (`loadAnimator`).
pub fn loadAnimator(self: Assets, handle: asset.AnimatorHandle) Error!void {
    return self.vtab.loadAnimator(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// A loaded animator file's bytes, or `null` if it isn't loaded. Never loads and never fails. Valid
/// until the asset is unloaded.
pub fn animatorBytes(self: Assets, handle: asset.AnimatorHandle) ?[]const u8 {
    return self.vtab.animatorBytes(self.ctx, handle);
}

/// How many times what is loaded has been reloaded: a number that changes when an asset this hands
/// out changes under it — a reload after a build, for an app that declared `reload_assets`
/// (`application.Declaration`). Whatever was taken from an accessor — a texture's handle, an atlas's
/// layout, a scene's bytes — is valid until it changes, so an app that keeps anything built from them
/// (quads, parsed prefabs) compares this each frame and builds them again when it moves. A tilemap's
/// pointer is kept through a reload, its contents replaced. Never changes for an app that did not
/// declare reloading.
pub fn revision(self: Assets) u64 {
    return self.vtab.revision(self.ctx);
}

/// Serve the artifacts under `artifact_root` — the directory holding a `manifest.json` and what it
/// names — from now on, instead of the ones this was serving: for an app that hosts another program's
/// assets and changes program, as an editor opening another project does, or a launcher choosing a
/// game. Every asset must be unloaded first (`error.AssetsStillLoaded`), so nothing handed out outlives
/// the root it came from; a manifest that cannot be read leaves the old root served. The revision
/// moves.
pub fn openRoot(self: Assets, artifact_root: []const u8) Error!void {
    return self.vtab.openRoot(self.ctx, artifact_root) catch |err| return boundary.receive(Error, err);
}

/// Drops one reference to `handle`, and releases what it loaded when that was the last. A no-op
/// if it is not loaded.
///
/// Releasing a texture, atlas or font destroys its GPU texture, which is freed once no frame in
/// flight can sample it (`Gpu.Context`, Destroying resources): an unload costs no stall, whenever it
/// is made.
pub fn unload(self: Assets, handle: Handle) void {
    self.vtab.unload(self.ctx, handle);
}

pub const VTab = struct {
    /// Without a GPU the implementation fills these with functions failing `error.NeedsGpu`
    /// (the loads) or returning `null` (the accessors).
    loadTexture: *const fn (*anyopaque, TextureHandle) Error!void,
    texture: *const fn (*anyopaque, TextureHandle) ?Texture,
    waitUntilResident: *const fn (*anyopaque, Handle) Error!void,
    loadAtlas: *const fn (*anyopaque, AtlasHandle) Error!void,
    atlas: *const fn (*anyopaque, AtlasHandle) ?Atlas,
    loadFont: *const fn (*anyopaque, asset.FontHandle) Error!void,
    font: *const fn (*anyopaque, asset.FontHandle) ?Font,
    loadShader: *const fn (*anyopaque, ShaderHandle) Error!void,
    shaderCode: *const fn (*anyopaque, ShaderHandle) ?Gpu.Pipeline.ShaderCode,
    loadScene: *const fn (*anyopaque, SceneHandle) Error!void,
    sceneBytes: *const fn (*anyopaque, SceneHandle) ?[]const u8,
    loadTilemap: *const fn (*anyopaque, TilemapHandle) Error!void,
    tilemap: *const fn (*anyopaque, TilemapHandle) ?*const asset.Tilemap,
    loadPrefab: *const fn (*anyopaque, asset.PrefabHandle) Error!void,
    prefabBytes: *const fn (*anyopaque, asset.PrefabHandle) ?[]const u8,
    loadAnimator: *const fn (*anyopaque, asset.AnimatorHandle) Error!void,
    animatorBytes: *const fn (*anyopaque, asset.AnimatorHandle) ?[]const u8,
    unload: *const fn (*anyopaque, Handle) void,
    revision: *const fn (*anyopaque) u64,
    openRoot: *const fn (*anyopaque, []const u8) Error!void,
};

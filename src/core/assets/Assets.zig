//! The backend-agnostic asset service an app is handed (`application.Context.assets`), by the runtime
//! or by whatever else runs it.
//!
//! Always present: loading files off disk has no platform constraint, so there is no config flag for
//! it. **Textures, atlases and fonts need a GPU, and without one their loads fail with `error.NeedsGpu`** —
//! a named error at the load, not a compile error and not a silent no-op:
//! - Not a compile error any more. It was one, which made this type a function of the app's `Config`
//!   — and with it everything that holds one: `AtlasSet`, `TilemapSet`, `Scene.loadAsset`,
//!   `tilemap.buildQuads`, what a game was handed, and so every game (`Game(config)`), whose
//!   type then differed between two configs that differed in nothing it used. One bit of the config
//!   was being threaded through every layer above to turn a mistake no app had made into a compile
//!   error.
//! - Not a no-op either. The case that would want one — the same app on a platform without a GPU —
//!   needs the app to know it is headless anyway (it creates renderers, and is handed a device), and
//!   an app that forgot would sail past a no-op load and fail later, in `resolve`, far from the cause.
//!   The error fails at the load that should not have happened.
//!
//! A fat pointer. The runtime implements it (`runtime/asset_manager/manager.zig`, `Manager.assets()`) —
//! `core` cannot import `runtime`, so the interface has to live here — and a host may hand what it runs
//! one over the runtime's: the editor serves the tilemaps it is painting and the scene it is editing
//! that way (`editor/src/document/TileEdits.zig`, `editor/src/play/ServedScene.zig`).
//!
//! **Loading and access are separate, deliberately.** `loadTexture`/`loadShader` are where the cost
//! and the failure live — a decode, a GPU upload, a missing file. `texture`/`shaderCode` never load
//! and never fail; they return `null` if the asset isn't resident.
//!
//! **What is loaded is replaced only by a reload**, which an app asks for by declaring
//! `reload_assets` and sees through `revision`: a build changes an artifact, the runtime reads it
//! again, and the revision moves. Otherwise a loaded asset never changes while it is loaded.
//!
//! **Loads are counted.** The first load does the work; each later one takes another reference and
//! returns at once; each `unload` drops one, and the asset is freed when the last goes. So two owners
//! that know nothing of each other — an editor and the game it hosts — can hold one atlas, and either
//! may finish first. The rule that comes with it: **balance every load with exactly one unload**, and
//! never unload what you did not load, because the count cannot tell owners apart and an extra unload
//! frees an asset someone else is still using.
//!
//! That split is what lets a system hold an *asset* handle and resolve it per use, rather than
//! resolving once and holding the resource handle. Per-use resolution keeps this manager the single
//! point of indirection, which is what makes unloading, hot-reload and streaming possible later —
//! and it is only safe if resolving can't trigger a decode mid-frame. Callers substitute a
//! placeholder of their own on `null` — there is **no** engine-provided one. `Renderer2D` used to
//! hold a 1x1 white texture, but it only ever padded unused descriptor slots and was never reachable;
//! bindless removed the padding and the texture with it.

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
pub fn loadTexture(self: Assets, handle: TextureHandle) !void {
    return self.vtab.loadTexture(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// Submit staged uploads and block until `handle`'s copy has completed. Takes the kind-tagged
/// handle because an atlas has a page to wait on too, and a shader has nothing to wait on.
///
/// For load-time paths only. A system that runs every frame should poll `texture` and draw
/// a placeholder while it is `null`, rather than stalling on the GPU.
pub fn waitUntilResident(self: Assets, handle: Handle) !void {
    return self.vtab.waitUntilResident(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// Reads an atlas's layout and uploads its page image. Counted, like `loadTexture`.
///
/// An atlas owns its page rather than referencing a separate texture asset, so this is the
/// only call needed — and the page is subject to the same residency rule as any texture:
/// `atlas` keeps returning `null` until the transfer queue has finished the copy.
/// `error.NeedsGpu` in an app without a GPU.
pub fn loadAtlas(self: Assets, handle: AtlasHandle) !void {
    return self.vtab.loadAtlas(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// The loaded atlas, or `null` until its page is resident. Never loads, never fails.
///
/// The returned view borrows the manager's layout, so it stays valid until the atlas is
/// unloaded. Resolve it per frame rather than holding it, for the reason in the module
/// comment above.
pub fn atlas(self: Assets, handle: AtlasHandle) ?Atlas {
    return self.vtab.atlas(self.ctx, handle);
}

/// Reads a font's layout and uploads its distance-field page. Counted, like `loadTexture`; the page
/// is subject to the same residency rule, so `font` returns `null` until its copy is done. A font owns
/// its page, as an atlas does. `error.NeedsGpu` in an app without a GPU.
pub fn loadFont(self: Assets, handle: asset.FontHandle) !void {
    return self.vtab.loadFont(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// The loaded font, or `null` until its page is resident. Never loads, never fails. Borrows the
/// manager's layout, valid until the font is unloaded — resolve it per use, as an atlas.
pub fn font(self: Assets, handle: asset.FontHandle) ?Font {
    return self.vtab.font(self.ctx, handle);
}

/// Reads a shader's SPIR-V. Counted, like `loadTexture`. Works without a GPU — it touches no GPU.
pub fn loadShader(self: Assets, handle: ShaderHandle) !void {
    return self.vtab.loadShader(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// The GPU texture for a loaded asset, or `null` if it isn't loaded. Never loads, never
/// fails — safe to call every frame.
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
/// Bytes only: parsing them into authored entities is `engine.scene.Scene.parse` (or
/// `engine.scene.loadAsset`, which loads and parses), because the components a scene holds are the
/// engine's, and `core` cannot see `engine`.
pub fn loadScene(self: Assets, handle: SceneHandle) !void {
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
/// The tileset atlas it names is not loaded: drawing it is `renderer2d.tilemap`'s job, through an
/// `AssetSet`, which also owns the atlas's lifetime.
pub fn loadTilemap(self: Assets, handle: TilemapHandle) !void {
    return self.vtab.loadTilemap(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// A loaded tilemap, or `null` if it isn't loaded. Never loads and never fails. The pointer, and what
/// it holds, are valid until the asset is unloaded: a loaded asset does not change.
///
/// Parsed here, unlike a scene's bytes, because the format is `asset`'s own — `core` can read
/// it, and the build has already validated it.
pub fn tilemap(self: Assets, handle: TilemapHandle) ?*const asset.Tilemap {
    return self.vtab.tilemap(self.ctx, handle);
}

/// Reads a prefab file — a scene file of one entity. Counted, like `loadScene`, and works without a
/// GPU. Bytes only, as a scene's: `engine.scene` parses them.
pub fn loadPrefab(self: Assets, handle: asset.PrefabHandle) !void {
    return self.vtab.loadPrefab(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// A loaded prefab file's bytes, or `null` if it isn't loaded. Never loads and never fails. Valid
/// until the asset is unloaded.
pub fn prefabBytes(self: Assets, handle: asset.PrefabHandle) ?[]const u8 {
    return self.vtab.prefabBytes(self.ctx, handle);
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

/// Drops one reference to `handle`, and releases what it loaded when that was the last. A no-op
/// if it is not loaded.
///
/// Do not unload a texture in the same frame it was first used: the backend asserts there
/// is no pending transfer batch, and the upload is not flushed until the frame's submit.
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
    unload: *const fn (*anyopaque, Handle) void,
    revision: *const fn (*anyopaque) u64,
};

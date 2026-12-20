//! The asset service an app is handed (`application.Context.assets`), by the runtime or by whatever
//! else runs it. A fat pointer: the runtime's asset manager implements it, and a host may hand what it
//! runs one of its own, answering some assets itself and forwarding the rest to the runtime's.
//!
//! **A load starts; `wait` and `status` say how it went.** A `load*` call takes a reference and starts
//! the work — reading the file, decoding it, uploading it — which may finish later: `wait` blocks until
//! it has, and returns the load's error; `status` answers at once, loading, ready, or the error. A load
//! fails at once only for what is known at once — a handle the manifest lacks, a device needed and
//! missing, out of memory, or a load an implementation does within the call — and then takes no
//! reference.
//!
//! **Loading and access are separate.** The accessors (`texture`, `atlas`, `shaderCode`, …) never
//! load and never fail; they return `null` until the asset is ready, so they are safe to call every
//! frame. Hold the *asset* handle and resolve it each time you use it, rather than holding what it
//! resolves to. Substitute a placeholder of your own on `null`: there is no engine-provided one.
//!
//! **Loads are counted.** The first load does the work; each later one takes another reference and
//! returns at once; each `unload` drops one, and the asset is freed when the last goes. So two owners
//! that know nothing of each other — an editor and the game it hosts — can hold one atlas, and either
//! may finish first. The rule that comes with it: **balance every load that returned with exactly one
//! unload, whether the asset loaded or failed**, and never unload what you did not load, because the
//! count cannot tell owners apart and an extra unload frees an asset someone else is still using. A
//! failed load keeps its error until its last unload, so every owner sees it; a load after that tries
//! again.
//!
//! **Textures, atlases, fonts and meshes need a GPU.** Without one their loads fail with
//! `error.AssetNeedsGpu` and their accessors return `null`. Shaders, scenes, tilemaps, rigs, rig clips, prefabs, animators,
//! collision meshes and a mesh's triangles load without one.
//!
//! **Sounds need audio.** Without it — an app that declared none, a manager made with none — a sound's
//! load fails with `error.AssetNeedsAudio` and `sound` returns `null`.
//!
//! **Every kind is found and kept here, and decoded here when its types are below the engine.** A
//! texture, an atlas, a font, a mesh, a collision mesh, a tilemap, a rig, a rig clip and a sound come back decoded; a scene, a prefab and an animator come
//! back as their file's bytes, because what their fields are — the engine's components, its animators'
//! states — is the engine's, which this service cannot name. The engine parses them (`engine.scene2d.load`), as a shader's code is the
//! device's to compile.
//!
//! **What is loaded is replaced only by a reload**, which an app asks for by declaring
//! `reload_assets` and sees through `revision`: a build changes an artifact, the runtime reads it
//! again, and the revision moves. Otherwise a loaded asset never changes while it is loaded.

const asset = @import("asset");
const Gpu = @import("../gpu/gpu.zig");

pub const Atlas = @import("Atlas.zig");
pub const Font = @import("Font.zig");
pub const Mesh = @import("Mesh.zig");
pub const CollisionMesh = @import("CollisionMesh.zig");
pub const MeshTriangles = @import("MeshTriangles.zig");
pub const Texture = @import("Texture.zig");
pub const Sound = @import("Sound.zig");

const boundary = @import("../boundary/boundary.zig");

const Assets = @This();

/// Where a load is: still working, or ready — what its accessor answers. A failed load is its error
/// instead (`status`).
pub const Status = enum { loading, ready };

/// What a load can fail with: the asset's own errors, reading its file, decoding it, and the device's
/// for those that upload. One set, so an error crosses a binary boundary by name (`core.boundary`).
pub const Error = Gpu.Context.Error || error{
    AssetNotFound,
    AssetNotLoaded,
    AssetNeedsGpu,
    /// A sound's load where there is no audio to make it in.
    AssetNeedsAudio,
    /// `openRoot` while an asset is loaded.
    AssetsStillLoaded,
    /// `openRoot` on a root whose manifest cannot be read, or is not a manifest.
    AssetManifestUnreadable,
    AssetManifestInvalid,
    ShaderArtifactInvalid,
    AtlasLayoutInvalid,
    AtlasLayoutUnreadable,
    FontLayoutInvalid,
    FontLayoutUnreadable,
    MeshLayoutInvalid,
    MeshLayoutUnreadable,
    MeshBufferSizeMismatch,
    MeshIndexOutOfRange,
    MeshClusterInvalid,
    CollisionMeshLayoutInvalid,
    CollisionMeshLayoutUnreadable,
    CollisionMeshBufferSizeMismatch,
    CollisionMeshIndexOutOfRange,
    CollisionMeshValuesInvalid,
    CollisionMeshTreeMalformed,
    CollisionMeshBoundsInvalid,
    TilemapInvalid,
    RigInvalid,
    RigClipInvalid,
    AtlasNormalPageSizeMismatch,
    SoundClipUnrecognized,
    SoundClipVersionUnsupported,
    SoundClipFormatUnknown,
    SoundClipChannelsUnsupported,
    SoundClipRateOutOfRange,
    SoundClipEmpty,
    SoundClipLengthMismatch,
    TextureImageUnrecognized,
    TextureImageVersionUnsupported,
    TextureImageFormatUnknown,
    TextureImageSizeInvalid,
    TextureImageLevelsInvalid,
    TextureImageLengthMismatch,
    /// A baked texture in another format than its asset's metadata asks: baked from other metadata.
    TextureImageFormatMismatch,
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
    Canceled,
    SystemResources,
    ConnectionResetByPeer,
    NotOpenForReading,
    SocketUnconnected,
    WouldBlock,
    LockViolation,
    NoSpaceLeft,
    DeviceBusy,
    NoDevice,
    FileBusy,
    ProcessFdQuotaExceeded,
    SystemFdQuotaExceeded,
    PathAlreadyExists,
    SymLinkLoop,
    ReadOnlyFileSystem,
    NetworkNotFound,
    PipeBusy,
    AntivirusInterference,
    FileLocksUnsupported,
    Streaming,
};

ctx: *anyopaque,
vtab: *const VTab,

/// Starts decoding and uploading a texture on the first load; a later load takes another reference
/// and returns at once. Balance each with one `unload`.
///
/// The texture is **not** ready when this returns: it is decoded, then copied on the transfer queue,
/// independently of frames, and `texture` keeps returning `null` until the GPU has finished the copy,
/// which is what callers substitute a placeholder for.
///
/// Use `wait` where blocking is acceptable (startup, a level load), or poll `status` or `texture`
/// every frame where it is not. `error.AssetNeedsGpu` in an app without a GPU.
pub fn loadTexture(self: Assets, handle: asset.TextureHandle) Error!void {
    return self.vtab.loadTexture(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// Block until the load of `handle` has finished — read, decoded and, for a texture, an atlas, a font
/// or a mesh, uploaded — and return its error if it failed. `error.AssetNotLoaded` for a handle not loaded.
/// Takes the kind-tagged handle because any kind may be waited for.
///
/// For load-time paths. A system that runs every frame polls `status` or the accessor, and draws a
/// placeholder meanwhile, rather than stalling.
pub fn wait(self: Assets, handle: asset.Handle) Error!void {
    return self.vtab.wait(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// Where the load of `handle` is, at once: `.loading`, `.ready` — its accessor answers — or the
/// load's error. `error.AssetNotLoaded` for a handle not loaded.
pub fn status(self: Assets, handle: asset.Handle) Error!Status {
    return self.vtab.status(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// Starts reading an atlas's layout and uploading its page image. Counted, like `loadTexture`.
///
/// An atlas owns its page rather than referencing a separate texture asset, so this is the
/// only call needed — and the page is subject to the same residency rule as any texture:
/// `atlas` keeps returning `null` until the transfer queue has finished the copy.
/// `error.AssetNeedsGpu` in an app without a GPU.
pub fn loadAtlas(self: Assets, handle: asset.AtlasHandle) Error!void {
    return self.vtab.loadAtlas(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// The loaded atlas, or `null` until its page is resident. Never loads, never fails.
///
/// The returned view borrows the manager's layout, so it stays valid until the atlas is
/// unloaded or reloaded (`revision`). Resolve it per use rather than holding it.
pub fn atlas(self: Assets, handle: asset.AtlasHandle) ?Atlas {
    return self.vtab.atlas(self.ctx, handle);
}

/// Starts reading a font's layout and uploading its distance-field page. Counted, like `loadTexture`; the page
/// is subject to the same residency rule, so `font` returns `null` until its copy is done. A font owns
/// its page, as an atlas does. `error.AssetNeedsGpu` in an app without a GPU.
pub fn loadFont(self: Assets, handle: asset.FontHandle) Error!void {
    return self.vtab.loadFont(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// The loaded font, or `null` until its page is resident. Never loads, never fails. Borrows the
/// manager's layout, valid until the font is unloaded or reloaded (`revision`) — resolve it per use,
/// as an atlas.
pub fn font(self: Assets, handle: asset.FontHandle) ?Font {
    return self.vtab.font(self.ctx, handle);
}

/// Starts reading a shader's SPIR-V. Counted, like `loadTexture`. Works without a GPU — it touches no GPU.
pub fn loadShader(self: Assets, handle: asset.ShaderHandle) Error!void {
    return self.vtab.loadShader(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// The loaded texture, or `null` until it is resident — not loaded, or its copy not finished. Never
/// loads, never fails — safe to call every frame. Valid until the texture is unloaded or reloaded
/// (`revision`).
pub fn texture(self: Assets, handle: asset.TextureHandle) ?Texture {
    return self.vtab.texture(self.ctx, handle);
}

/// The SPIR-V for a loaded shader, or `null` until it is ready. The slice stays valid
/// until the asset is unloaded, so it may be held across pipeline creation.
pub fn shaderCode(self: Assets, handle: asset.ShaderHandle) ?Gpu.Pipeline.ShaderCode {
    return self.vtab.shaderCode(self.ctx, handle);
}

/// Starts reading a scene file. Counted, like `loadTexture`, and works without a GPU — it touches none.
///
/// Bytes only, because the components a scene holds are the engine's: `engine.scene2d.load` loads,
/// parses and runs a scene, and `engine.scene2d.Scene2D.parse` reads the bytes into its data alone.
pub fn loadScene(self: Assets, handle: asset.SceneHandle) Error!void {
    return self.vtab.loadScene(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// A loaded scene file's bytes, or `null` until it is ready. Never loads and never fails.
/// Valid until the asset is unloaded; `Scene.parse` copies everything it needs, so an app can
/// unload straight after parsing.
///
/// Bytes rather than a reader: an accessor that may be called any number of times must not
/// hand out a shared, stateful cursor. Wrap them in `std.Io.Reader.fixed`, or call
/// `Scene.parse`.
pub fn sceneBytes(self: Assets, handle: asset.SceneHandle) ?[]const u8 {
    return self.vtab.sceneBytes(self.ctx, handle);
}

/// Starts reading and parsing a tilemap file. Counted, like `loadTexture`, and works without a GPU — it
/// touches none.
///
/// The tileset atlas it names is not loaded with it: whatever draws the map loads that, and owns
/// its lifetime.
pub fn loadTilemap(self: Assets, handle: asset.TilemapHandle) Error!void {
    return self.vtab.loadTilemap(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// A loaded tilemap, or `null` until it is ready. Never loads and never fails. The pointer is valid
/// until the asset is unloaded; what it holds changes only on a reload (`revision`).
///
/// Parsed, unlike a scene's bytes, because the format is `asset`'s own and the build has already
/// validated it.
pub fn tilemap(self: Assets, handle: asset.TilemapHandle) ?*const asset.Tilemap {
    return self.vtab.tilemap(self.ctx, handle);
}

/// Starts reading and parsing a rig file — a 2D skeleton, its slots and its parts. Counted, like
/// `loadTexture`, and works without a GPU, as a tilemap's load does.
///
/// The atlases its parts name are not loaded with it: whatever draws the rig loads those, and owns
/// their lifetime.
pub fn loadRig(self: Assets, handle: asset.RigHandle) Error!void {
    return self.vtab.loadRig(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// A loaded rig, or `null` until it is ready. Never loads and never fails. The pointer is valid until
/// the asset is unloaded; what it holds changes only on a reload (`revision`).
///
/// Parsed, as a tilemap is: the format is `asset`'s own and the build has already validated it.
pub fn rig(self: Assets, handle: asset.RigHandle) ?*const asset.Rig {
    return self.vtab.rig(self.ctx, handle);
}

/// Starts reading and parsing a rig clip — one animation of a rig. Counted, like `loadTexture`, and
/// works without a GPU.
///
/// The rig it names is not loaded with it, and it is not checked against that rig here: whatever
/// plays the clip loads the rig and checks the clip against it (`asset.RigClip.checkAgainst`) — the
/// build already has, for the rig the registry held.
pub fn loadRigClip(self: Assets, handle: asset.RigClipHandle) Error!void {
    return self.vtab.loadRigClip(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// A loaded rig clip, or `null` until it is ready. Never loads and never fails. The pointer is valid
/// until the asset is unloaded; what it holds changes only on a reload (`revision`).
pub fn rigClip(self: Assets, handle: asset.RigClipHandle) ?*const asset.RigClip {
    return self.vtab.rigClip(self.ctx, handle);
}

/// Starts reading a prefab file — a tree of entities, in a scene file's shape. Counted, like `loadScene`, and works without a
/// GPU. Bytes only, as a scene's: `engine.scene` parses them.
pub fn loadPrefab(self: Assets, handle: asset.PrefabHandle) Error!void {
    return self.vtab.loadPrefab(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// A loaded prefab file's bytes, or `null` until it is ready. Never loads and never fails. Valid
/// until the asset is unloaded.
pub fn prefabBytes(self: Assets, handle: asset.PrefabHandle) ?[]const u8 {
    return self.vtab.prefabBytes(self.ctx, handle);
}

/// Starts reading an animator file. Counted, like `loadScene`, and works without a GPU. Bytes only, as a
/// scene's: `engine.scene` parses them (`loadAnimator`).
pub fn loadAnimator(self: Assets, handle: asset.AnimatorHandle) Error!void {
    return self.vtab.loadAnimator(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// A loaded animator file's bytes, or `null` until it is ready. Never loads and never fails. Valid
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
/// Releasing a texture, atlas, font or mesh destroys its GPU textures and buffers, which are freed once
/// no frame in flight can read them (`Gpu.Context`, Destroying resources): an unload costs no stall,
/// whenever it is made. Releasing a sound destroys it in the mixer, stopping every voice playing it.
pub fn unload(self: Assets, handle: asset.Handle) void {
    self.vtab.unload(self.ctx, handle);
}

/// Starts reading a mesh's layout and buffer and uploading them, with the texture pages its materials
/// name. Counted, like `loadTexture`; `mesh` returns `null` until every upload is done. A mesh owns its
/// buffer and its pages, as a font owns its page. The buffer is checked before it reaches the device —
/// its size against the layout's counts, every index against its vertices, every cluster's triangles
/// against the indices — and refused by name (`error.MeshBufferSizeMismatch`,
/// `error.MeshIndexOutOfRange`, `error.MeshClusterInvalid`), since nothing on the device reports a
/// vertex pulled past the end. `error.AssetNeedsGpu` in an app without a GPU.
pub fn loadMesh(self: Assets, handle: asset.MeshHandle) Error!void {
    return self.vtab.loadMesh(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// The loaded mesh, or `null` until its buffers and textures are resident. Never loads, never fails.
/// Borrows the manager's layout and texture list, valid until the mesh is unloaded or reloaded
/// (`revision`) — resolve it per use, as an atlas is.
pub fn mesh(self: Assets, handle: asset.MeshHandle) ?Mesh {
    return self.vtab.mesh(self.ctx, handle);
}

/// Starts reading a collision mesh's layout and buffer into memory. Counted, like `loadTexture`;
/// `collisionMesh` returns `null` until it is read. Needs no GPU. Its buffer is checked whole before it
/// is handed out — its size, every index, every corner, the tree — and refused by the format's name
/// (`error.CollisionMeshBufferSizeMismatch`, `CollisionMeshIndexOutOfRange`, `CollisionMeshValuesInvalid`,
/// `CollisionMeshTreeMalformed`, `CollisionMeshBoundsInvalid`), so a search through it never leaves it.
pub fn loadCollisionMesh(self: Assets, handle: asset.CollisionMeshHandle) Error!void {
    return self.vtab.loadCollisionMesh(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// The loaded collision mesh, or `null` until it is read. Never loads, never fails. Borrows the
/// manager's memory, valid until the collision mesh is unloaded or reloaded (`revision`).
pub fn collisionMesh(self: Assets, handle: asset.CollisionMeshHandle) ?CollisionMesh {
    return self.vtab.collisionMesh(self.ctx, handle);
}

/// Reads a mesh's triangles into memory (`MeshTriangles`) for a question asked of its surface on the
/// CPU — what a game or an editor picks by — apart from the mesh a renderer draws, which keeps none in
/// memory: so only a mesh something asks about costs its triangles twice. Counted apart from `loadMesh`:
/// balance each with one `unloadMeshTriangles`. Needs no GPU. Read within the call, so a failure — a
/// handle the manifest lacks, a file that cannot be read, a buffer refused as `loadMesh` refuses one — is
/// returned here and takes no reference.
pub fn loadMeshTriangles(self: Assets, handle: asset.MeshHandle) Error!void {
    return self.vtab.loadMeshTriangles(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// The mesh's triangles, or `null` while none of their loads is unbalanced. Never loads, never fails.
/// Borrows the manager's memory, valid until their last unload or a reload (`revision`).
pub fn meshTriangles(self: Assets, handle: asset.MeshHandle) ?MeshTriangles {
    return self.vtab.meshTriangles(self.ctx, handle);
}

/// One `loadMeshTriangles` balanced; the triangles are freed with the last. A no-op for triangles not
/// loaded.
pub fn unloadMeshTriangles(self: Assets, handle: asset.MeshHandle) void {
    self.vtab.unloadMeshTriangles(self.ctx, handle);
}

/// Starts reading a baked sound (`asset.SoundClip`) and making it in the mixer. Counted, like
/// `loadTexture`; `sound` returns `null` until it is made. The file is checked whole and refused by the
/// format's name (`error.SoundClipUnrecognized`, …). The sound is the asset's: its last unload destroys
/// it and a reload replaces it, each stopping its voices. `error.AssetNeedsAudio` where there is no
/// audio.
pub fn loadSound(self: Assets, handle: asset.SoundHandle) Error!void {
    return self.vtab.loadSound(self.ctx, handle) catch |err| return boundary.receive(Error, err);
}

/// The loaded sound, or `null` until it is made. Never loads, never fails. Its handle is valid until
/// the sound is unloaded or reloaded (`revision`): resolve it per use, as a texture is.
pub fn sound(self: Assets, handle: asset.SoundHandle) ?Sound {
    return self.vtab.sound(self.ctx, handle);
}

pub const VTab = struct {
    /// Without a GPU the implementation fills these with functions failing `error.AssetNeedsGpu`
    /// (the loads) or returning `null` (the accessors).
    loadTexture: *const fn (*anyopaque, asset.TextureHandle) Error!void,
    texture: *const fn (*anyopaque, asset.TextureHandle) ?Texture,
    wait: *const fn (*anyopaque, asset.Handle) Error!void,
    status: *const fn (*anyopaque, asset.Handle) Error!Status,
    loadAtlas: *const fn (*anyopaque, asset.AtlasHandle) Error!void,
    atlas: *const fn (*anyopaque, asset.AtlasHandle) ?Atlas,
    loadFont: *const fn (*anyopaque, asset.FontHandle) Error!void,
    font: *const fn (*anyopaque, asset.FontHandle) ?Font,
    loadMesh: *const fn (*anyopaque, asset.MeshHandle) Error!void,
    mesh: *const fn (*anyopaque, asset.MeshHandle) ?Mesh,
    loadCollisionMesh: *const fn (*anyopaque, asset.CollisionMeshHandle) Error!void,
    collisionMesh: *const fn (*anyopaque, asset.CollisionMeshHandle) ?CollisionMesh,
    loadMeshTriangles: *const fn (*anyopaque, asset.MeshHandle) Error!void,
    meshTriangles: *const fn (*anyopaque, asset.MeshHandle) ?MeshTriangles,
    unloadMeshTriangles: *const fn (*anyopaque, asset.MeshHandle) void,
    /// Without audio, `loadSound` fails with `error.AssetNeedsAudio` and `sound` returns `null`.
    loadSound: *const fn (*anyopaque, asset.SoundHandle) Error!void,
    sound: *const fn (*anyopaque, asset.SoundHandle) ?Sound,
    loadShader: *const fn (*anyopaque, asset.ShaderHandle) Error!void,
    shaderCode: *const fn (*anyopaque, asset.ShaderHandle) ?Gpu.Pipeline.ShaderCode,
    loadScene: *const fn (*anyopaque, asset.SceneHandle) Error!void,
    sceneBytes: *const fn (*anyopaque, asset.SceneHandle) ?[]const u8,
    loadTilemap: *const fn (*anyopaque, asset.TilemapHandle) Error!void,
    tilemap: *const fn (*anyopaque, asset.TilemapHandle) ?*const asset.Tilemap,
    loadRig: *const fn (*anyopaque, asset.RigHandle) Error!void,
    rig: *const fn (*anyopaque, asset.RigHandle) ?*const asset.Rig,
    loadRigClip: *const fn (*anyopaque, asset.RigClipHandle) Error!void,
    rigClip: *const fn (*anyopaque, asset.RigClipHandle) ?*const asset.RigClip,
    loadPrefab: *const fn (*anyopaque, asset.PrefabHandle) Error!void,
    prefabBytes: *const fn (*anyopaque, asset.PrefabHandle) ?[]const u8,
    loadAnimator: *const fn (*anyopaque, asset.AnimatorHandle) Error!void,
    animatorBytes: *const fn (*anyopaque, asset.AnimatorHandle) ?[]const u8,
    unload: *const fn (*anyopaque, asset.Handle) void,
    revision: *const fn (*anyopaque) u64,
    openRoot: *const fn (*anyopaque, []const u8) Error!void,
};

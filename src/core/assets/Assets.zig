//! The backend-agnostic asset service an application sees.
//!
//! Always present: loading files off disk has no platform constraint, so there is no config flag
//! for it. What *is* gated is the individual operation — `texture` uploads to a GPU and so is a
//! compile error in a build without a GPU, while `shaderCode`, `sceneBytes` and `unload` are always
//! available.
//!
//! Modelled on `core.Presentation`: a fat pointer whose implementation lives in `src/runtime/`
//! (`runtime/AssetManager/`, adapted by `runtime/assets.zig`). `core` cannot import `runtime`, so
//! the interface has to live here even though there is exactly one implementation.
//!
//! **Loading and access are separate, deliberately.** `loadTexture`/`loadShader` are where the cost
//! and the failure live — a decode, a GPU upload, a missing file. `texture`/`shaderCode` never load
//! and never fail; they return `null` if the asset isn't resident.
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
const config_mod = @import("config");

pub const Config = config_mod.Config;
pub const Handle = asset.Handle;
pub const TextureHandle = asset.TextureHandle;
pub const ShaderHandle = asset.ShaderHandle;
pub const AtlasHandle = asset.AtlasHandle;
pub const SceneHandle = asset.SceneHandle;
pub const TilemapHandle = asset.TilemapHandle;
pub const Atlas = @import("Atlas.zig");

pub fn Assets(comptime config: Config) type {
    return struct {
        ctx: *anyopaque,
        vtab: *const VTab,

        const Self = @This();

        /// Decodes and uploads a texture on the first load; a later load takes another reference and
        /// returns at once. Balance each with one `unload`.
        ///
        /// Staging only: the copy runs on the transfer queue, independently of frames, and the
        /// texture is **not** resident when this returns. `texture` keeps returning `null` until the
        /// GPU finishes the copy, which is what callers substitute a placeholder for.
        ///
        /// Use `waitUntilResident` where blocking is acceptable (startup), or poll `texture` every
        /// frame where it is not.
        pub fn loadTexture(self: Self, handle: TextureHandle) !void {
            if (comptime !config.hasGpu()) {
                @compileError("Texture assets require gpu to be configured.");
            }
            return self.vtab.loadTexture(self.ctx, handle);
        }

        /// Submit staged uploads and block until `handle`'s copy has completed. Takes the kind-tagged
        /// handle because an atlas has a page to wait on too, and a shader has nothing to wait on.
        ///
        /// For load-time paths only. A system that runs every frame should poll `texture` and draw
        /// a placeholder while it is `null`, rather than stalling on the GPU.
        pub fn waitUntilResident(self: Self, handle: Handle) !void {
            if (comptime !config.hasGpu()) {
                @compileError("Texture assets require gpu to be configured.");
            }
            return self.vtab.waitUntilResident(self.ctx, handle);
        }

        /// Reads an atlas's layout and uploads its page image. Counted, like `loadTexture`.
        ///
        /// An atlas owns its page rather than referencing a separate texture asset, so this is the
        /// only call needed — and the page is subject to the same residency rule as any texture:
        /// `atlas` keeps returning `null` until the transfer queue has finished the copy.
        pub fn loadAtlas(self: Self, handle: AtlasHandle) !void {
            if (comptime !config.hasGpu()) {
                @compileError("Atlas assets require gpu to be configured.");
            }
            return self.vtab.loadAtlas(self.ctx, handle);
        }

        /// The loaded atlas, or `null` until its page is resident. Never loads, never fails.
        ///
        /// The returned view borrows the manager's layout, so it stays valid until the atlas is
        /// unloaded. Resolve it per frame rather than holding it, for the reason in the module
        /// comment above.
        pub fn atlas(self: Self, handle: AtlasHandle) ?Atlas {
            if (comptime !config.hasGpu()) {
                @compileError("Atlas assets require gpu to be configured.");
            }
            return self.vtab.atlas(self.ctx, handle);
        }

        /// Reads a shader's SPIR-V. Counted, like `loadTexture`. Works without a GPU — it touches no GPU.
        pub fn loadShader(self: Self, handle: ShaderHandle) !void {
            return self.vtab.loadShader(self.ctx, handle);
        }

        /// The GPU texture for a loaded asset, or `null` if it isn't loaded. Never loads, never
        /// fails — safe to call every frame.
        pub fn texture(self: Self, handle: TextureHandle) ?Gpu.Texture.Handle {
            if (comptime !config.hasGpu()) {
                @compileError("Texture assets require gpu to be configured.");
            }
            return self.vtab.texture(self.ctx, handle);
        }

        /// The SPIR-V for a loaded shader, or `null` if it isn't loaded. The slice stays valid
        /// until the asset is unloaded, so it may be held across pipeline creation.
        pub fn shaderCode(self: Self, handle: ShaderHandle) ?Gpu.Pipeline.ShaderCode {
            return self.vtab.shaderCode(self.ctx, handle);
        }

        /// Reads a scene file. Counted, like `loadTexture`, and works without a GPU — it touches none.
        ///
        /// Bytes only: parsing them into authored entities is `engine.scene.Scene(Authored).parse`,
        /// because only the game's authored type says what a scene's fields are, and `core` cannot
        /// see `engine`.
        pub fn loadScene(self: Self, handle: SceneHandle) !void {
            return self.vtab.loadScene(self.ctx, handle);
        }

        /// A loaded scene file's bytes, or `null` if it isn't loaded. Never loads and never fails.
        /// Valid until the asset is unloaded; `Scene.parse` copies everything it needs, so a game can
        /// unload straight after parsing.
        ///
        /// Bytes rather than a reader: an accessor that may be called any number of times must not
        /// hand out a shared, stateful cursor. Wrap them in `std.Io.Reader.fixed`, or call
        /// `Scene.parse`.
        pub fn sceneBytes(self: Self, handle: SceneHandle) ?[]const u8 {
            return self.vtab.sceneBytes(self.ctx, handle);
        }

        /// Reads and parses a tilemap file. Counted, like `loadTexture`, and works without a GPU — it
        /// touches none.
        /// The tileset atlas it names is not loaded: drawing it is `engine.Tilemap`'s job, through an
        /// `AtlasSet`, which also owns the atlas's lifetime.
        pub fn loadTilemap(self: Self, handle: TilemapHandle) !void {
            return self.vtab.loadTilemap(self.ctx, handle);
        }

        /// A loaded tilemap, or `null` if it isn't loaded. Never loads and never fails. The pointer is
        /// valid until the asset is unloaded; what it holds, until then or `replaceTilemap`.
        ///
        /// Parsed here, unlike a scene's bytes, because the format is `asset`'s own — `core` can read
        /// it, and the build has already validated it.
        pub fn tilemap(self: Self, handle: TilemapHandle) ?*const asset.tilemap {
            return self.vtab.tilemap(self.ctx, handle);
        }

        /// Make a loaded tilemap hold `map` instead — a tile brush's edit. Checked as a loaded file is,
        /// and copied. The pointer `tilemap` returns stays the same and shows the new cells; anything
        /// read out of it before is gone. On error the old map stays. Neither takes nor drops a
        /// reference. `error.AssetNotLoaded` if it is not loaded.
        pub fn replaceTilemap(self: Self, handle: TilemapHandle, map: *const asset.tilemap) !void {
            return self.vtab.replaceTilemap(self.ctx, handle, map);
        }

        /// Drops one reference to `handle`, and releases what it loaded when that was the last. A no-op
        /// if it is not loaded.
        ///
        /// Do not unload a texture in the same frame it was first used: the backend asserts there
        /// is no pending transfer batch, and the upload is not flushed until the frame's submit.
        pub fn unload(self: Self, handle: Handle) void {
            self.vtab.unload(self.ctx, handle);
        }

        pub const VTab = struct {
            /// The texture entries are absent without a GPU — there is no implementation to
            /// point them at, since the manager's own are compile errors in that build.
            loadTexture: if (config.hasGpu())
                *const fn (*anyopaque, TextureHandle) anyerror!void
            else
                void,
            texture: if (config.hasGpu())
                *const fn (*anyopaque, TextureHandle) ?Gpu.Texture.Handle
            else
                void,
            waitUntilResident: if (config.hasGpu())
                *const fn (*anyopaque, Handle) anyerror!void
            else
                void,
            loadAtlas: if (config.hasGpu())
                *const fn (*anyopaque, AtlasHandle) anyerror!void
            else
                void,
            atlas: if (config.hasGpu())
                *const fn (*anyopaque, AtlasHandle) ?Atlas
            else
                void,
            loadShader: *const fn (*anyopaque, ShaderHandle) anyerror!void,
            shaderCode: *const fn (*anyopaque, ShaderHandle) ?Gpu.Pipeline.ShaderCode,
            loadScene: *const fn (*anyopaque, SceneHandle) anyerror!void,
            sceneBytes: *const fn (*anyopaque, SceneHandle) ?[]const u8,
            loadTilemap: *const fn (*anyopaque, TilemapHandle) anyerror!void,
            tilemap: *const fn (*anyopaque, TilemapHandle) ?*const asset.tilemap,
            replaceTilemap: *const fn (*anyopaque, TilemapHandle, *const asset.tilemap) anyerror!void,
            unload: *const fn (*anyopaque, Handle) void,
        };
    };
}

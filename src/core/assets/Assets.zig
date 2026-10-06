//! The backend-agnostic asset service an application sees.
//!
//! Always present: loading files off disk has no platform constraint, so there is no config flag
//! for it. What *is* gated is the individual operation — `texture` uploads to a GPU and so is a
//! compile error in a build without graphics, while `shaderCode` and `unload` are always available.
//!
//! Modelled on `core.Presentation`: a fat pointer whose implementation lives in `src/runtime/`
//! (`runtime/AssetManager/`, adapted by `runtime/assets.zig`). `core` cannot import `runtime`, so
//! the interface has to live here even though there is exactly one implementation.
//!
//! **Loading and access are separate, deliberately.** `loadTexture`/`loadShader` are where the cost
//! and the failure live — a decode, a GPU upload, a missing file. `texture`/`shaderCode` never load
//! and never fail; they return `null` if the asset isn't resident.
//!
//! That split is what lets a system hold an *asset* handle and resolve it per use, rather than
//! resolving once and holding the resource handle. Per-use resolution keeps this manager the single
//! point of indirection, which is what makes unloading, hot-reload and streaming possible later —
//! and it is only safe if resolving can't trigger a decode mid-frame. Callers substitute a
//! placeholder of their own on `null` — there is **no** engine-provided one. `BatchRenderer` used to
//! hold a 1x1 white texture, but it only ever padded unused descriptor slots and was never reachable;
//! bindless removed the padding and the texture with it.

const asset = @import("asset");
const Graphics = @import("../graphics/Graphics.zig");
const config_mod = @import("config");

pub const Config = config_mod.Config;
pub const Handle = asset.Handle;
pub const TextureHandle = asset.TextureHandle;
pub const ShaderHandle = asset.ShaderHandle;
pub const AtlasHandle = asset.AtlasHandle;
pub const Atlas = @import("Atlas.zig");

pub fn Assets(comptime config: Config) type {
    return struct {
        ctx: *anyopaque,
        vtab: *const VTab,

        const Self = @This();

        /// Decodes and uploads a texture. Idempotent, so callers needn't track what they loaded.
        ///
        /// Staging only: the copy runs on the transfer queue, independently of frames, and the
        /// texture is **not** resident when this returns. `texture` keeps returning `null` until the
        /// GPU finishes the copy, which is what callers substitute a placeholder for.
        ///
        /// Use `waitUntilResident` where blocking is acceptable (startup), or poll `texture` every
        /// frame where it is not.
        pub fn loadTexture(self: Self, handle: TextureHandle) !void {
            if (comptime !config.hasGraphics()) {
                @compileError("Texture assets require graphics to be configured.");
            }
            return self.vtab.loadTexture(self.ctx, handle);
        }

        /// Submit staged uploads and block until `handle`'s copy has completed. Takes the kind-tagged
        /// handle because an atlas has a page to wait on too, and a shader has nothing to wait on.
        ///
        /// For load-time paths only. A system that runs every frame should poll `texture` and draw
        /// a placeholder while it is `null`, rather than stalling on the GPU.
        pub fn waitUntilResident(self: Self, handle: Handle) !void {
            if (comptime !config.hasGraphics()) {
                @compileError("Texture assets require graphics to be configured.");
            }
            return self.vtab.waitUntilResident(self.ctx, handle);
        }

        /// Reads an atlas's layout and uploads its page image. Idempotent.
        ///
        /// An atlas owns its page rather than referencing a separate texture asset, so this is the
        /// only call needed — and the page is subject to the same residency rule as any texture:
        /// `atlas` keeps returning `null` until the transfer queue has finished the copy.
        pub fn loadAtlas(self: Self, handle: AtlasHandle) !void {
            if (comptime !config.hasGraphics()) {
                @compileError("Atlas assets require graphics to be configured.");
            }
            return self.vtab.loadAtlas(self.ctx, handle);
        }

        /// The loaded atlas, or `null` until its page is resident. Never loads, never fails.
        ///
        /// The returned view borrows the manager's layout, so it stays valid until the atlas is
        /// unloaded. Resolve it per frame rather than holding it, for the reason in the module
        /// comment above.
        pub fn atlas(self: Self, handle: AtlasHandle) ?Atlas {
            if (comptime !config.hasGraphics()) {
                @compileError("Atlas assets require graphics to be configured.");
            }
            return self.vtab.atlas(self.ctx, handle);
        }

        /// Reads a shader's SPIR-V. Idempotent. Works without graphics — it touches no GPU.
        pub fn loadShader(self: Self, handle: ShaderHandle) !void {
            return self.vtab.loadShader(self.ctx, handle);
        }

        /// The GPU texture for a loaded asset, or `null` if it isn't loaded. Never loads, never
        /// fails — safe to call every frame.
        pub fn texture(self: Self, handle: TextureHandle) ?Graphics.Texture.Handle {
            if (comptime !config.hasGraphics()) {
                @compileError("Texture assets require graphics to be configured.");
            }
            return self.vtab.texture(self.ctx, handle);
        }

        /// The SPIR-V for a loaded shader, or `null` if it isn't loaded. The slice stays valid
        /// until the asset is unloaded, so it may be held across pipeline creation.
        pub fn shaderCode(self: Self, handle: ShaderHandle) ?Graphics.Pipeline.ShaderCode {
            return self.vtab.shaderCode(self.ctx, handle);
        }

        /// Releases whatever `handle` had loaded. A no-op if it was never loaded.
        ///
        /// Do not unload a texture in the same frame it was first used: the backend asserts there
        /// is no pending transfer batch, and the upload is not flushed until the frame's submit.
        pub fn unload(self: Self, handle: Handle) void {
            self.vtab.unload(self.ctx, handle);
        }

        pub const VTab = struct {
            /// The texture entries are absent without graphics — there is no implementation to
            /// point them at, since the manager's own are compile errors in that build.
            loadTexture: if (config.hasGraphics())
                *const fn (*anyopaque, TextureHandle) anyerror!void
            else
                void,
            texture: if (config.hasGraphics())
                *const fn (*anyopaque, TextureHandle) ?Graphics.Texture.Handle
            else
                void,
            waitUntilResident: if (config.hasGraphics())
                *const fn (*anyopaque, Handle) anyerror!void
            else
                void,
            loadAtlas: if (config.hasGraphics())
                *const fn (*anyopaque, AtlasHandle) anyerror!void
            else
                void,
            atlas: if (config.hasGraphics())
                *const fn (*anyopaque, AtlasHandle) ?Atlas
            else
                void,
            loadShader: *const fn (*anyopaque, ShaderHandle) anyerror!void,
            shaderCode: *const fn (*anyopaque, ShaderHandle) ?Graphics.Pipeline.ShaderCode,
            unload: *const fn (*anyopaque, Handle) void,
        };
    };
}

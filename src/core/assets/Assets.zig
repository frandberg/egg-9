//! The backend-agnostic asset service an application sees.
//!
//! Modelled on `core.Presentation`: a fat pointer whose implementation lives in `src/runtime/`
//! (`runtime/AssetManager/`, adapted by `runtime/assets.zig`). `core` cannot import `runtime`, so
//! the interface has to live here even though there is exactly one implementation.
//!
//! Loading is on demand — `texture`/`shaderCode` load and cache on first use. There is no separate
//! "load this first" call to forget.

const asset = @import("asset");
const Graphics = @import("../graphics/Graphics.zig");

const Assets = @This();

ctx: *anyopaque,
vtab: *const VTab,

pub const Handle = asset.Handle;
pub const TextureHandle = asset.TextureHandle;
pub const ShaderHandle = asset.ShaderHandle;

/// The GPU texture for an asset, uploading it on first use.
///
/// The upload is staged, not immediate: it becomes resident at the next frame's submit. Sampling it
/// in that frame is fine — the barrier is recorded in the same command stream.
pub fn texture(self: Assets, handle: TextureHandle) !Graphics.Texture.Handle {
    return self.vtab.texture(self.ctx, handle);
}

/// The SPIR-V for a shader asset, reading it on first use. The returned slice stays valid until the
/// asset is unloaded, so it may be held across pipeline creation and reused.
pub fn shaderCode(self: Assets, handle: ShaderHandle) !Graphics.Pipeline.ShaderCode {
    return self.vtab.shaderCode(self.ctx, handle);
}

/// Releases whatever `handle` had loaded. A no-op if it was never loaded.
///
/// Do not unload a texture in the same frame it was first used: the backend asserts there is no
/// pending transfer batch, and the upload is not flushed until the frame's submit.
pub fn unload(self: Assets, handle: Handle) void {
    self.vtab.unload(self.ctx, handle);
}

pub const VTab = struct {
    texture: *const fn (*anyopaque, TextureHandle) anyerror!Graphics.Texture.Handle,
    shaderCode: *const fn (*anyopaque, ShaderHandle) anyerror!Graphics.Pipeline.ShaderCode,
    unload: *const fn (*anyopaque, Handle) void,
};

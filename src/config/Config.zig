//! What the engine builds in. A field is optional here only when a *platform* may not provide it —
//! a headless build has no window system, no GPU and no audio output. Subsystems with no such constraint (the asset
//! manager, for one) are always present; where they depend on an optional system, the individual
//! *operation* is gated instead. See `core.Assets`, whose texture, atlas and font loads fail with
//! `error.AssetNeedsGpu` without a GPU while scenes, prefabs, tilemaps and shaders always load.

const gpu_config = @import("gpu.zig");
const window_system_config = @import("window_system.zig");
const audio_config = @import("audio.zig");

const Config = @This();

window_system: ?window_system_config.WindowSystemConfig = null,
gpu: ?gpu_config.GpuConfig = null,
/// A mixer and the output it plays through, for an app declaring audio (`Declaration.audio`).
audio: ?audio_config.AudioConfig = null,

pub fn validate(comptime self: Config) void {
    if (self.gpu) |gfx| {
        if (comptime gfx.presentation and self.window_system == null) {
            @compileError("Presentation requires a window system to be configured.");
        }
    }
}

pub fn hasGpu(comptime self: Config) bool {
    return self.gpu != null;
}

pub fn hasWindowSystem(comptime self: Config) bool {
    return self.window_system != null;
}

pub fn hasAudio(comptime self: Config) bool {
    return self.audio != null;
}

/// Whether a GPU is configured and records frames.
pub fn hasRendering(comptime self: Config) bool {
    const gfx = self.gpu orelse return false;
    return gfx.rendering;
}

/// Whether a GPU is configured and presents to windows.
pub fn hasPresentation(comptime self: Config) bool {
    const gfx = self.gpu orelse return false;
    return gfx.presentation;
}

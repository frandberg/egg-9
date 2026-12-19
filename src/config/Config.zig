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

/// Refuse, as a compile error, a configuration no program can run: presentation with no window system
/// to present to, and an audio configuration with no bus, no voice or no room for a call. Each refusal
/// is a compile error, which no test can provoke at run time; they have no test.
pub fn validate(comptime self: Config) void {
    if (self.gpu) |gfx| {
        if (comptime gfx.presentation and self.window_system == null) {
            @compileError("Presentation requires a window system to be configured.");
        }
    }
    if (self.audio) |sound| {
        if (sound.max_buses == 0) @compileError("`audio.max_buses` is at least one: the mixer's root bus is one of them.");
        if (sound.max_voices == 0) @compileError("`audio.max_voices` is at least one: a mixer of no voices plays nothing.");
        if (sound.command_capacity == 0) @compileError("`audio.command_capacity` is at least one: a queue of no calls refuses every call.");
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

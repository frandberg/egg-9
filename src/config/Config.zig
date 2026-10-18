//! What the engine builds in. A field is optional here only when a *platform* may not provide it —
//! a headless build has no window system and no GPU. Subsystems with no such constraint (the asset
//! manager, for one) are always present; where they depend on an optional system, the individual
//! *operation* is gated instead. See `core.Assets`, whose texture and atlas loads fail with
//! `error.NeedsGpu` without a GPU while scenes, tilemaps and shaders always load.

const gpu_config = @import("gpu.zig");
const window_system_config = @import("window_system.zig");

const Config = @This();

window_system: ?window_system_config.WindowSystemConfig = null,
gpu: ?gpu_config.GpuConfig = null,

pub fn validate(comptime self: Config) void {
    if (self.gpu) |gfx| {
        if (comptime gfx.enablePresentation() and self.window_system == null) {
            @compileError("Presentation requires a window system to be configured.");
        }
    }
}

/// Named so call sites read as one condition rather than re-deriving `!= null` each time.
pub fn hasGpu(comptime self: Config) bool {
    return self.gpu != null;
}

pub fn hasWindowSystem(comptime self: Config) bool {
    return self.window_system != null;
}

pub fn enableRendering(comptime self: Config) bool {
    if (self.gpu) |gfx| {
        return gfx.enableRendering();
    }
    return false;
}

pub fn enablePresentation(comptime self: Config) bool {
    if (self.gpu) |gfx| {
        return gfx.enablePresentation();
    }
    return false;
}

//! Surfaces for an app's windows: what a frame is presented to.
//!
//! **The surface's whole life is this service's.** An app creates one for its window and destroys it
//! here; in between, the runtime keeps it the window's size, resizing it on `window_resized` before
//! the app hears of the event — the app forwards nothing. `Gpu.Context` has no surface lifecycle, so
//! a game holding the device cannot touch its host's surface. See `CLAUDE.md` beside this file for why
//! this is the runtime's rather than every app's.

const core = @import("core");
const WindowSystem = core.WindowSystem;
const Gpu = core.Gpu;
const WindowHandle = WindowSystem.WindowHandle;

const Presentation = @This();

ctx: *anyopaque,
vtab: *const VTab,

pub const SurfaceHandle = Gpu.SurfaceHandle;

pub fn createSurfaceForWindow(self: Presentation, window_handle: WindowHandle) !SurfaceHandle {
    const surface_handle = SurfaceHandle.next();
    try self.vtab.createSurfaceForWindow(self.ctx, window_handle, surface_handle);
    return surface_handle;
}

/// Waits for the device: an in-flight frame may still be presenting to it.
pub fn destroySurface(self: Presentation, surface_handle: SurfaceHandle) void {
    self.vtab.destroySurface(self.ctx, surface_handle);
}

/// `window` and the surface made for it, as an output — what `imgui.Gui` draws on and reads its
/// window through.
pub fn output(self: Presentation, window_handle: WindowHandle) WindowSystem.Output {
    return self.vtab.output(self.ctx, window_handle);
}

pub const VTab = struct {
    createSurfaceForWindow: *const fn (*anyopaque, WindowHandle, SurfaceHandle) anyerror!void,
    destroySurface: *const fn (*anyopaque, SurfaceHandle) void,
    output: *const fn (*anyopaque, WindowHandle) WindowSystem.Output,
};

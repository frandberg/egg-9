const WindowSystem = @import("../window_system/WindowSystem.zig");
const Graphics = @import("../graphics/Graphics.zig");
const WindowHandle = WindowSystem.WindowHandle;

const Presentation = @This();

ctx: *anyopaque,
vtab: *const VTab,

pub const SurfaceHandle = Graphics.SurfaceHandle;

pub fn createPresentSurfaceForWindow(self: Presentation, window_handle: WindowHandle) !SurfaceHandle {
    const surface_handle = SurfaceHandle.next();
    try self.vtab.createPresentSurfaceForWindow(self.ctx, window_handle, surface_handle);
    return surface_handle;
}

pub fn destroyPresentSurface(self: Presentation, surface_handle: SurfaceHandle) void {
    self.vtab.destroyPresentSurface(self.ctx, surface_handle);
}

pub const VTab = struct {
    createPresentSurfaceForWindow: *const fn (*anyopaque, WindowHandle, SurfaceHandle) anyerror!void,
    destroyPresentSurface: *const fn (*anyopaque, SurfaceHandle) void,
};

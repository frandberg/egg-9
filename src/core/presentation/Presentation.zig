const WindowSystem = @import("../window_system/WindowSystem.zig");
const Graphics = @import("../graphics/Graphics.zig");
const WindowHandle = WindowSystem.WindowHandle;

const Presentation = @This();

ctx: *anyopaque,
vtab: *const VTab,

pub const SurfaceHandle = Graphics.SurfaceHandle;

pub fn createSurfaceForWindow(self: Presentation, window_handle: WindowHandle) !SurfaceHandle {
    const surface_handle = SurfaceHandle.next();
    try self.vtab.createSurfaceForWindow(self.ctx, window_handle, surface_handle);
    return surface_handle;
}

pub fn destroySurface(self: Presentation, surface_handle: SurfaceHandle) void {
    self.vtab.destroySurface(self.ctx, surface_handle);
}

pub const VTab = struct {
    createSurfaceForWindow: *const fn (*anyopaque, WindowHandle, SurfaceHandle) anyerror!void,
    destroySurface: *const fn (*anyopaque, SurfaceHandle) void,
};

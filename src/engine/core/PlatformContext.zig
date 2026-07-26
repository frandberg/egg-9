const std = @import("std");
const WindowSystem = @import("../window_system/WindowSystem.zig");
const Graphics = @import("../graphics/Graphics.zig");

const WindowHandle = WindowSystem.WindowHandle;
const SurfaceHandle = Graphics.SurfaceHandle;
const PlatformContext = @This();

ctx: *anyopaque,
vtab: *const VTab,

ws: WindowSystem.Context,
gfx: Graphics.Context,

pub fn createWindowSurface(self: *const PlatformContext, window_handle: WindowHandle) !SurfaceHandle {
    const surface_handle = SurfaceHandle.next();
    try self.vtab.create_window_surface(self.ctx, window_handle, surface_handle);
    return surface_handle;
}

pub const VTab = struct {
    create_window_surface: *const fn (*anyopaque, WindowSystem.WindowHandle, SurfaceHandle) anyerror!void,
};

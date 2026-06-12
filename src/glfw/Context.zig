const std = @import("std");
const glfw = @import("glfw");
const engine = @import("engine");
const Gfx = engine.Graphics;

const WindowManager = @import("WindowManager.zig");
const gi = @import("graphics_integration.zig");

const WindowSystem = engine.WindowSystem;

const Context = @This();
const WindowHandle = WindowSystem.WindowHandle;
const WindowSpec = WindowSystem.WindowSpec;

allocator: std.mem.Allocator,
window_manager: WindowManager,

const log = std.log.scoped(.glfw_context);
pub fn init(allocator: std.mem.Allocator) !Context {
    try glfw.init();
    errdefer glfw.terminate();

    const window_manager = WindowManager.init(allocator);

    return .{
        .allocator = allocator,
        .window_manager = window_manager,
    };
}

pub fn deinit(self: *Context) void {
    self.window_manager.deinit();
    glfw.terminate();
}

pub fn windowSystemContext(self: *Context) WindowSystem.Context {
    return .{
        .ctx = self,
        .vtab = &vtab,
    };
}

fn createWindow(ctx: *anyopaque, handle: WindowHandle, spec: WindowSpec) anyerror!void {
    const self: *Context = @ptrCast(@alignCast(ctx));
    try self.window_manager.createWindow(handle, spec);
}

fn destroyWindow(ctx: *anyopaque, handle: WindowHandle) void {
    const self: *Context = @ptrCast(@alignCast(ctx));
    self.window_manager.destroyWindow(handle);
}

fn windowSurfaceProvider(ctx: *anyopaque, handle: WindowHandle) ?Gfx.wsi.SurfaceProvider {
    const self: *Context = @ptrCast(@alignCast(ctx));
    const window = self.window_manager.windows.get(handle) orelse return null;
    return gi.windowSurfaceProvider(window);
}

fn pollEvents(_: *anyopaque) void {
    glfw.pollEvents();
}

const vtab: WindowSystem.Context.VTab = .{
    .create_window = &createWindow,
    .destroy_window = &destroyWindow,
    .window_surface_provider = &windowSurfaceProvider,
    .poll_events = &pollEvents,
};

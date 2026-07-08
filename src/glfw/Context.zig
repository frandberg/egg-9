const std = @import("std");
const glfw = @import("glfw");
const engine = @import("engine");
const Gfx = engine.Graphics;

const WindowManager = @import("WindowManager.zig");
const EventQueue = @import("EventQueue.zig");
const gi = @import("graphics_integration.zig");

const WindowSystem = engine.WindowSystem;
const Event = WindowSystem.Event;

const Context = @This();
const WindowHandle = WindowSystem.WindowHandle;
const WindowSpec = WindowSystem.WindowSpec;

allocator: std.mem.Allocator,
window_manager: WindowManager,
event_queue: EventQueue,

const log = std.log.scoped(.glfw_context);
pub fn init(allocator: std.mem.Allocator) !Context {
    try glfw.init();
    errdefer glfw.terminate();

    const window_manager = WindowManager.init(allocator);
    const event_queue = EventQueue.init(allocator);
    return .{
        .allocator = allocator,
        .window_manager = window_manager,
        .event_queue = event_queue,
    };
}

pub fn deinit(self: *Context) void {
    self.window_manager.deinit();
    self.event_queue.deinit();
    glfw.terminate();
}

pub fn windowSystemContext(self: *Context) WindowSystem.Context {
    return .{
        .ctx = self,
        .vtab = &.{
            .create_window = &createWindow,
            .destroy_window = &destroyWindow,
            .window_surface_provider = &windowSurfaceProvider,
            .poll_events = &pollEvents,
        },
    };
}

fn createWindow(ctx: *anyopaque, handle: WindowHandle, spec: WindowSpec) anyerror!void {
    const self: *Context = @ptrCast(@alignCast(ctx));
    try self.window_manager.createWindow(handle, spec);

    const window = self.window_manager.getWindow(handle).?;
    window.setUserPointer(self);
    EventCallbacks.setUp(window);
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

fn pollEvents(ctx: *anyopaque, allocator: std.mem.Allocator) []const Event {
    const self: *Context = @ptrCast(@alignCast(ctx));
    glfw.pollEvents();

    return self.event_queue.getEvents(allocator);
}

const EventCallbacks = struct {
    fn setUp(window: *glfw.Window) void {
        _ = window.setCloseCallback(&onQuit);
        _ = window.setFramebufferSizeCallback(&onFramebufferResize);
    }

    fn onQuit(window: *glfw.Window) callconv(.c) void {
        const self: *Context = window.getUserPointer(Context).?;
        self.event_queue.push(Event{ .window_quit = {} });
    }

    fn onFramebufferResize(window: *glfw.Window, width: c_int, height: c_int) callconv(.c) void {
        const self: *Context = window.getUserPointer(Context).?;
        const handle = self.window_manager.handleForWindow(window) orelse return;
        self.event_queue.push(Event{ .window_resized = .{
            .window = handle,
            .size = .{
                .width = @intCast(@max(width, 0)),
                .height = @intCast(@max(height, 0)),
            },
        } });
    }
};

const vtab: WindowSystem.Context.VTab = .{
    .create_window = &createWindow,
    .destroy_window = &destroyWindow,
    .window_surface_provider = &windowSurfaceProvider,
    .poll_events = &pollEvents,
};

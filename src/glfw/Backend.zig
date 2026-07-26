const std = @import("std");
const glfw = @import("glfw");
const engine = @import("engine");
const Gfx = engine.Graphics;

const WindowManager = @import("WindowManager.zig");
const EventQueue = @import("EventQueue.zig");
const gi = @import("graphics_integration.zig");

const WindowSystem = engine.WindowSystem;
const Event = WindowSystem.Event;

const Backend = @This();
const WindowHandle = WindowSystem.WindowHandle;
const WindowSpec = WindowSystem.WindowSpec;

allocator: std.mem.Allocator,
window_manager: WindowManager,
event_queue: EventQueue,

const log = std.log.scoped(.glfw_backend);
pub fn init(allocator: std.mem.Allocator) !Backend {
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

pub fn deinit(self: *Backend) void {
    self.window_manager.deinit();
    self.event_queue.deinit();
    glfw.terminate();
}

pub fn windowSystemContext(self: *Backend) WindowSystem.Context {
    return .{
        .ctx = self,
        .vtab = &.{
            .create_window = &createWindow,
            .destroy_window = &destroyWindow,
        },
    };
}

pub fn pollEvents(self: *Backend, allocator: std.mem.Allocator) []const Event {
    glfw.pollEvents();
    return self.event_queue.getEvents(allocator);
}

pub fn vulkanWsiSupport(_: *const Backend) gi.vk.WsiSupport {
    return gi.vulkanWsiSupport();
}

pub fn vulkanSurfaceProvider(self: *const Backend, window_handle: WindowHandle) !gi.vk.SurfaceProvider {
    const window = self.window_manager.getWindow(window_handle) orelse return error.WindowNotFound;
    return gi.vulkanSurfaceProvider(window);
}

fn createWindow(ctx: *anyopaque, handle: WindowHandle, spec: WindowSpec) anyerror!void {
    const self: *Backend = @ptrCast(@alignCast(ctx));
    try self.window_manager.createWindow(handle, spec);

    const window = self.window_manager.getWindow(handle).?;
    window.setUserPointer(self);
    EventCallbacks.setUp(window);
}

fn destroyWindow(ctx: *anyopaque, handle: WindowHandle) void {
    const self: *Backend = @ptrCast(@alignCast(ctx));
    self.window_manager.destroyWindow(handle);
}

const EventCallbacks = struct {
    fn setUp(window: *glfw.Window) void {
        _ = window.setCloseCallback(&onQuit);
        _ = window.setFramebufferSizeCallback(&onFramebufferResize);
    }

    fn onQuit(window: *glfw.Window) callconv(.c) void {
        const self: *Backend = window.getUserPointer(Backend).?;
        self.event_queue.push(Event{ .window_quit = {} });
    }

    fn onFramebufferResize(window: *glfw.Window, width: c_int, height: c_int) callconv(.c) void {
        const self: *Backend = window.getUserPointer(Backend).?;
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
};

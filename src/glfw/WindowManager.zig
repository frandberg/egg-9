const std = @import("std");
const utils = @import("utils");
const glfw = @import("glfw");
const math = @import("math");
const engine = @import("engine");

const assert = utils.assert;

const Manager = @This();

const WindowSystem = engine.WindowSystem;
const WindowSpec = WindowSystem.window.Spec;
const WindowHandle = WindowSystem.window.Handle;

const EventQueue = @import("EventQueue.zig");
const Event = engine.WindowSystem.Event;

const log = std.log.scoped(.glfw_window_manager);

const HandleToWindowMap = std.array_hash_map.Auto(WindowHandle, *glfw.Window);
const WindowToHandleMap = std.array_hash_map.Auto(*glfw.Window, WindowHandle);

pub const empty = Manager{};

allcoator: std.mem.Allocator,

windows: HandleToWindowMap = .empty,
handles: WindowToHandleMap = .empty,

pub fn init(allocator: std.mem.Allocator) Manager {
    return .{
        .allcoator = allocator,
    };
}

pub fn deinit(self: *Manager) void {
    for (self.windows.values()) |window| {
        window.destroy();
    }
    self.windows.deinit(self.allcoator);
    self.handles.deinit(self.allcoator);
}

pub fn createWindow(self: *Manager, handle: WindowHandle, spec: WindowSpec, event_queue: *EventQueue) anyerror!void {
    const glfwDefaultWindowHints = @extern(*const fn () callconv(.c) void, .{
        .name = "glfwDefaultWindowHints",
        .library_name = "glfw",
    });

    glfwDefaultWindowHints();
    glfw.windowHint(.client_api, .no_api);
    glfw.windowHint(.visible, true);
    glfw.windowHint(.resizable, true);
    glfw.windowHint(.maximized, false);

    const window = try glfw.createWindow(
        @intCast(spec.size.width),
        @intCast(spec.size.height),
        spec.title,
        null,
        null,
    );
    errdefer window.destroy();

    try self.windows.put(self.allcoator, handle, window);
    errdefer _ = self.windows.swapRemove(handle);

    try self.handles.put(self.allcoator, window, handle);
    errdefer _ = self.handles.swapRemove(self.allcoator, window);

    window.setUserPointer(event_queue);
    EventCallbacks.setUp(window);
}

pub fn destroyWindow(self: *Manager, handle: WindowHandle) void {
    const window = self.windows.fetchSwapRemove(handle) orelse {
        log.warn("Attempted to destroy non-existent window: {f}", .{handle});
        return;
    };
    window.value.destroy();

    assert(self.handles.swapRemove(window.value), "No window with handle {} to remove\n", .{handle});
}

const EventCallbacks = struct {
    fn setUp(window: *glfw.Window) void {
        _ = window.setCloseCallback(&onQuit);
    }
    fn onQuit(window: *glfw.Window) callconv(.c) void {
        const event_queue: *EventQueue = window.getUserPointer(EventQueue).?;
        event_queue.push(Event{ .window_quit = {} });
    }
};

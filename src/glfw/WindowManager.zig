const std = @import("std");
const utils = @import("utils");
const glfw = @import("glfw");
const math = @import("math");
const core = @import("core");

const assert = utils.assert;

const Manager = @This();

const WindowSystem = core.WindowSystem;
const WindowSpec = WindowSystem.WindowSpec;
const WindowHandle = WindowSystem.WindowHandle;

const log = std.log.scoped(.glfw);

const HandleToWindowMap = std.array_hash_map.Auto(WindowHandle, *glfw.Window);
const WindowToHandleMap = std.array_hash_map.Auto(*glfw.Window, WindowHandle);

allocator: std.mem.Allocator,

windows: HandleToWindowMap = .empty,
handles: WindowToHandleMap = .empty,

pub fn init(allocator: std.mem.Allocator) Manager {
    return .{
        .allocator = allocator,
    };
}

pub fn deinit(self: *Manager) void {
    for (self.windows.values()) |window| {
        window.destroy();
    }
    self.windows.deinit(self.allocator);
    self.handles.deinit(self.allocator);
}

/// What `createWindow` fails with: GLFW's refusal, or out of memory keeping the window.
pub const CreateWindowError = glfw.Error || std.mem.Allocator.Error;

pub fn createWindow(self: *Manager, handle: WindowHandle, spec: WindowSpec) CreateWindowError!void {
    glfw.WindowHint.reset();
    glfw.WindowHint.set(.client_api, .no_api);
    glfw.WindowHint.set(.visible, true);
    glfw.WindowHint.set(.resizable, true);
    glfw.WindowHint.set(.maximized, false);

    const window = try glfw.createWindow(
        @intCast(spec.size.width),
        @intCast(spec.size.height),
        spec.title,
        null,
        null,
    );
    errdefer window.destroy();

    try self.windows.put(self.allocator, handle, window);
    errdefer _ = self.windows.swapRemove(handle);

    // Last, with no errdefer after it: nothing below can fail.
    try self.handles.put(self.allocator, window, handle);
}

pub fn destroyWindow(self: *Manager, handle: WindowHandle) void {
    const window = self.windows.fetchSwapRemove(handle) orelse {
        log.warn("Attempted to destroy non-existent window: {f}", .{handle});
        return;
    };
    window.value.destroy();

    assert(self.handles.swapRemove(window.value), "No window with handle {} to remove\n", .{handle});
}

pub fn getWindow(self: *const Manager, handle: WindowHandle) ?*glfw.Window {
    return self.windows.get(handle);
}

pub fn handleForWindow(self: *const Manager, window: *glfw.Window) ?WindowHandle {
    return self.handles.get(window);
}

const std = @import("std");
const utils = @import("utils");
const glfw = @import("glfw");
const math = @import("math");
const vk = @import("vulkan");
const engine = @import("engine");
const gfx = @import("graphics");

const assert = std.debug.assert;

const Manager = @This();

const WindowSystem = engine.WindowSystem;
const WindowSpec = WindowSystem.window.Spec;
const WindowHandle = WindowSystem.window.Handle;

const log = std.log.scoped(.glfw_window_manager);

const WindowMap = std.array_hash_map.Auto(WindowHandle, *glfw.Window);

pub const empty = Manager{};

allcoator: std.mem.Allocator,
windows: WindowMap = .empty,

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
}

pub fn createWindow(self: *Manager, handle: WindowHandle, spec: WindowSpec) anyerror!void {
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

    try self.windows.put(self.allcoator, handle, window);
}

pub fn destroyWindow(self: *Manager, handle: WindowHandle) void {
    const window = self.windows.fetchSwapRemove(handle) orelse {
        log.warn("Attempted to destroy non-existent window: {f}", .{handle});
        return;
    };
    window.value.destroy();
    std.debug.assert(self.windows.swapRemove(handle));
}

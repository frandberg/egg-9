const std = @import("std");
const glfw = @import("glfw_api");
const engine = @import("engine");
const graphics_backend = @import("graphics_backend.zig");
const WindowSystem = engine.WindowSystem;

pub const Api = enum {
    glfw,
};
pub const WindowSystemBackend = union(Api) {
    glfw: glfw.Backend,

    pub fn init(api: Api, allocator: std.mem.Allocator) !WindowSystemBackend {
        return switch (api) {
            .glfw => .{ .glfw = try glfw.Backend.init(allocator) },
        };
    }
    pub fn deinit(self: *WindowSystemBackend) void {
        switch (self.*) {
            .glfw => |*glfw_backend| glfw_backend.deinit(),
        }
    }

    pub fn pollEvents(self: *WindowSystemBackend, frame_allocator: std.mem.Allocator) []const WindowSystem.Event {
        return switch (self.*) {
            .glfw => |*glfw_backend| glfw_backend.pollEvents(frame_allocator),
        };
    }

    pub fn presentSupport(self: *WindowSystemBackend, comptime graphics_tag: graphics_backend.Api) graphics_backend.PresentSupport(graphics_tag) {
        return switch (self.*) {
            .glfw => |*glfw_backend| switch (graphics_tag) {
                .vulkan => glfw_backend.vulkanWsiSupport(),
            },
        };
    }

    pub fn presentSurfaceProvider(
        self: *WindowSystemBackend,
        comptime graphics_api: graphics_backend.Api,
        window_handle: WindowSystem.WindowHandle,
    ) !graphics_backend.PresentSurfaceProvider(graphics_api) {
        return switch (self.*) {
            .glfw => |*glfw_backdend| switch (graphics_api) {
                .vulkan => try glfw_backdend.vulkanSurfaceProvider(window_handle),
            },
        };
    }

    pub fn context(self: *WindowSystemBackend) WindowSystem.Context {
        return switch (self.*) {
            .glfw => |*glfw_backend| {
                return glfw_backend.windowSystemContext();
            },
        };
    }
};

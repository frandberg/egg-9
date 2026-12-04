const std = @import("std");
const glfw = @import("glfw_api");
const core = @import("core");
const config = @import("config");
const WindowSystem = core.WindowSystem;

pub const WindowSystemBackend = union(config.WindowSystemApi) {
    glfw: glfw.Backend,

    pub const InitError = glfw.Backend.InitError;

    pub fn init(allocator: std.mem.Allocator, api: config.WindowSystemApi) InitError!WindowSystemBackend {
        return switch (api) {
            .glfw => .{ .glfw = try glfw.Backend.init(allocator) },
        };
    }
    pub fn deinit(self: *WindowSystemBackend) void {
        switch (self.*) {
            .glfw => |*glfw_backend| glfw_backend.deinit(),
        }
    }

    pub fn pollEvents(self: *WindowSystemBackend, frame_allocator: std.mem.Allocator) std.mem.Allocator.Error![]const WindowSystem.Event {
        return switch (self.*) {
            .glfw => |*glfw_backend| try glfw_backend.pollEvents(frame_allocator),
        };
    }

    pub fn windowSystemContext(self: *WindowSystemBackend) WindowSystem.Context {
        return switch (self.*) {
            .glfw => |*glfw_backend| {
                return glfw_backend.windowSystemContext();
            },
        };
    }
};

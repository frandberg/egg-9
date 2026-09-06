const std = @import("std");
const glfw = @import("glfw_api");
const core = @import("core");
const WindowSystem = core.WindowSystem;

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

    pub fn context(self: *WindowSystemBackend) WindowSystem.Context {
        return switch (self.*) {
            .glfw => |*glfw_backend| {
                return glfw_backend.windowSystemContext();
            },
        };
    }
};

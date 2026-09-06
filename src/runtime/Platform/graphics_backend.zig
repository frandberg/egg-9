const std = @import("std");
const core = @import("core");
const Graphics = core.Graphics;
const vulkan = @import("vulkan_api");
const window_system_backend = @import("window_system_backend.zig");

pub const Api = enum {
    vulkan,
};

pub fn GraphicsBackend(comptime config: Graphics.Config, comptime window_system_api: ?window_system_backend.Api) type {
    const vulkan_wsi = vulkanWsiApi(config, window_system_api);

    return union(Api) {
        vulkan: vulkan.Backend(config, vulkan_wsi),

        const Self = @This();

        pub fn init(
            api: Api,
            allocator: std.mem.Allocator,
        ) !Self {
            return switch (api) {
                .vulkan => .{ .vulkan = try vulkan.Backend(config, vulkan_wsi).init(allocator) },
            };
        }

        pub fn deinit(self: *Self) void {
            switch (self.*) {
                .vulkan => |*vulkan_backend| vulkan_backend.deinit(),
            }
        }

        pub fn waitIdle(self: *Self) !void {
            return switch (self.*) {
                .vulkan => |*vulkan_backend| try vulkan_backend.waitIdle(),
            };
        }

        pub fn beginRendering(self: *Self) !core.Renderer {
            return switch (self.*) {
                .vulkan => |*vulkan_backend| vulkan_backend.beginRendering(),
            };
        }

        pub fn endRendering(self: *Self) !void {
            return switch (self.*) {
                .vulkan => |*vulkan_backend| try vulkan_backend.endRendering(),
            };
        }

        pub fn submit(self: *Self) !void {
            switch (self.*) {
                .vulkan => |*vulkan_backend| try vulkan_backend.submit(),
            }
        }

        pub fn present(self: *Self) !void {
            switch (self.*) {
                .vulkan => |*vulkan_backend| try vulkan_backend.present(),
            }
        }

        pub fn graphicsContext(self: *Self) Graphics.Context {
            return switch (self.*) {
                .vulkan => |*vulkan_backend| vulkan_backend.graphicsContext(),
            };
        }
    };
}

fn vulkanWsiApi(comptime config: Graphics.Config, comptime window_system_api: ?window_system_backend.Api) vulkan.wsi.Api {
    if (!config.present) return .none;

    const api = window_system_api orelse @compileError("Vulkan presentation requires a window-system backend.");
    return switch (api) {
        .glfw => .glfw,
    };
}

const std = @import("std");
const engine = @import("engine");
const Graphics = engine.Graphics;
const vulkan = @import("vulkan_api");

pub const Api = enum {
    vulkan,
};

pub fn GraphicsBackend(comptime config: Graphics.Config) type {
    return union(Api) {
        vulkan: vulkan.Backend(config),

        const Self = @This();

        pub fn init(
            api: Api,
            allocator: std.mem.Allocator,
        ) !Self {
            return switch (api) {
                .vulkan => .{ .vulkan = try vulkan.Backend(config).init(allocator) },
            };
        }

        pub fn initWithPresentSupport(
            backend_tag: Api,
            allocator: std.mem.Allocator,
            present_support: PresentSupport(backend_tag),
        ) !Self {
            return switch (backend_tag) {
                .vulkan => .{ .vulkan = try vulkan.Backend(config).initWithPresentSupport(allocator, present_support) },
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

        pub fn beginRendering(self: *Self) !engine.Renderer {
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

pub fn PresentSupport(comptime graphics_tag: Api) type {
    return switch (graphics_tag) {
        .vulkan => vulkan.wsi.Support,
    };
}

pub fn PresentSurfaceProvider(comptime graphics_tag: Api) type {
    return switch (graphics_tag) {
        .vulkan => vulkan.wsi.SurfaceProvider,
    };
}

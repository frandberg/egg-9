const std = @import("std");
const core = @import("core");
const Graphics = core.Graphics;
const vulkan = @import("vulkan_api");
const window_system_backend = @import("window_system_backend.zig");
const install_options = @import("install_options");

pub const Api = enum {
    vulkan,
};

pub const Bootstrap = union(Api) {
    vulkan: vulkan.Loader,

    pub fn init(
        api: Api,
        comptime window_system_api: ?window_system_backend.Api,
        allocator: std.mem.Allocator,
        environ: *std.process.Environ.Map,
    ) !Bootstrap {
        const install_mode = vulkan.Loader.InstallMode{
            .portable = install_options.portable,
            .dist = install_options.dist,
        };
        const sdk_root = environ.get("VULKAN_SDK");

        return switch (api) {
            .vulkan => .{ .vulkan = try vulkan.Loader.init(comptime vulkanWsiApi(window_system_api), install_mode, allocator, sdk_root) },
        };
    }

    pub fn deinit(self: *Bootstrap) void {
        switch (self.*) {
            .vulkan => |*loader| loader.deinit(),
        }
    }
};

pub fn GraphicsBackend(
    comptime config: Graphics.Config,
) type {
    return union(Api) {
        const VulkanBackend = vulkan.Backend(config);
        vulkan: VulkanBackend,

        const Self = @This();

        pub fn init(
            comptime window_system_api: ?window_system_backend.Api,
            allocator: std.mem.Allocator,
            bootstrap: Bootstrap,
        ) !Self {
            return switch (bootstrap) {
                .vulkan => |loader| .{ .vulkan = try VulkanBackend.init(vulkanWsiApi(window_system_api), allocator, loader) },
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

fn vulkanWsiApi(comptime window_system_api: ?window_system_backend.Api) ?vulkan.wsi.Api {
    const api = window_system_api orelse return null;
    return switch (api) {
        .glfw => .glfw,
    };
}

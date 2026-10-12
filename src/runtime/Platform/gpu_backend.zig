const std = @import("std");
const core = @import("core");
const config = @import("config");
const Gpu = core.Gpu;
const vulkan = @import("vulkan_api");
const install_options = @import("install_options");

pub const Bootstrap = union(config.GpuApi) {
    vulkan: vulkan.Loader,

    pub fn init(
        api: config.GpuApi,
        window_system_api: ?config.WindowSystemApi,
        allocator: std.mem.Allocator,
        environ: *std.process.Environ.Map,
    ) !Bootstrap {
        const install_mode = vulkan.Loader.InstallMode{
            .portable = install_options.portable,
            .dist = install_options.dist,
        };
        const sdk_root = environ.get("VULKAN_SDK");

        return switch (api) {
            .vulkan => .{ .vulkan = try vulkan.Loader.init(window_system_api, install_mode, allocator, sdk_root) },
        };
    }

    pub fn deinit(self: *Bootstrap) void {
        switch (self.*) {
            .vulkan => |*loader| loader.deinit(),
        }
    }
};

pub fn GpuBackend(
    comptime gpu_config: Gpu.Config,
) type {
    return union(config.GpuApi) {
        const VulkanBackend = switch (gpu_config.backend) {
            .vulkan => vulkan.Backend(gpu_config),
        };
        vulkan: VulkanBackend,

        const Self = @This();

        pub fn init(
            allocator: std.mem.Allocator,
            bootstrap: Bootstrap,
            window_system_api: ?config.WindowSystemApi,
            environ: *std.process.Environ.Map,
        ) !Self {
            return switch (bootstrap) {
                .vulkan => |loader| .{ .vulkan = try VulkanBackend.init(allocator, loader, window_system_api, environ) },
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

        pub fn beginRendering(self: *Self) !core.rendering.Frame {
            return switch (self.*) {
                .vulkan => |*vulkan_backend| vulkan_backend.beginRendering(),
            };
        }

        pub fn endRendering(self: *Self) !void {
            return switch (self.*) {
                .vulkan => |*vulkan_backend| try vulkan_backend.endRendering(),
            };
        }

        pub fn flushUploads(self: *Self) !void {
            return switch (self.*) {
                .vulkan => |*vulkan_backend| try vulkan_backend.flushUploads(),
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

        pub fn gpuContext(self: *Self) Gpu.Context {
            return switch (self.*) {
                .vulkan => |*vulkan_backend| vulkan_backend.gpuContext(),
            };
        }
    };
}

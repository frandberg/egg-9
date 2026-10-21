const std = @import("std");
const core = @import("core");
const math = @import("math");
const config = @import("config");
const Gpu = core.Gpu;
const vulkan = @import("vulkan_api");
const install_options = @import("install_options");
const integration = @import("integration.zig");
const WindowSystemBackend = @import("window_system_backend.zig").WindowSystemBackend;

pub const Bootstrap = union(config.GpuApi) {
    vulkan: vulkan.Loader,

    pub fn init(
        api: config.GpuApi,
        allocator: std.mem.Allocator,
        environ: *std.process.Environ.Map,
    ) !Bootstrap {
        const install_mode = vulkan.Loader.InstallMode{
            .portable = install_options.portable,
            .dist = install_options.dist,
        };
        const sdk_root = environ.get("VULKAN_SDK");

        return switch (api) {
            .vulkan => .{ .vulkan = try vulkan.Loader.init(install_mode, allocator, sdk_root) },
        };
    }

    pub fn deinit(self: *Bootstrap) void {
        switch (self.*) {
            .vulkan => |*loader| loader.deinit(),
        }
    }
};

/// How much the configured backend logs, as `std_options.log_scope_levels` says it: its level
/// (`VulkanConfig.log_level`) for its scope. A program's root alone can set that (`main.zig`).
pub fn listLogScopeLevels(comptime gpu_config: ?config.GpuConfig) []const std.log.ScopeLevel {
    const gpu = gpu_config orelse return &.{};
    return switch (gpu.backend) {
        .vulkan => |vulkan_config| &.{.{ .scope = vulkan.log_scope, .level = vulkan_config.log_level }},
    };
}

pub fn GpuBackend(
    comptime gpu_config: config.GpuConfig,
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
            /// The window system it will present through, already started; `null` for headless.
            window_system: ?*WindowSystemBackend,
            environ: *std.process.Environ.Map,
        ) !Self {
            return switch (bootstrap) {
                .vulkan => |loader| .{ .vulkan = try VulkanBackend.init(
                    allocator,
                    loader,
                    if (window_system) |ws| try integration.vulkanWsi(ws) else null,
                    try vulkan.readTransferQueuePreference(environ),
                ) },
            };
        }

        /// Not on `Gpu.Context`: a surface is the presentation service's (`runtime/presentation/`).
        pub fn resizeSurface(self: *Self, surface: Gpu.Surface.Handle, size: math.Size2Du) !void {
            switch (self.*) {
                .vulkan => |*vulkan_backend| try vulkan_backend.resizeSurface(surface, size),
            }
        }

        pub fn destroySurface(self: *Self, surface: Gpu.Surface.Handle) void {
            switch (self.*) {
                .vulkan => |*vulkan_backend| vulkan_backend.destroySurface(surface),
            }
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

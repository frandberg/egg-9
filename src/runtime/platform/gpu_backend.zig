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

    /// What `init` fails with: the GPU library not found or not usable.
    pub const InitError = vulkan.Loader.InitError;

    pub fn init(
        api: config.GpuApi,
        allocator: std.mem.Allocator,
        environ: *std.process.Environ.Map,
    ) InitError!Bootstrap {
        const installation: vulkan.Loader.InstallationKind = switch (install_options.kind) {
            .default => .default,
            .portable => .portable,
            .dist => .dist,
        };
        const sdk_root = environ.get("VULKAN_SDK");

        return switch (api) {
            .vulkan => .{ .vulkan = try vulkan.Loader.init(installation, allocator, sdk_root) },
        };
    }

    pub fn deinit(self: *Bootstrap) void {
        switch (self.*) {
            .vulkan => |*loader| loader.deinit(),
        }
    }
};

/// How much each backend logs unless the program's `std_options` says otherwise, as
/// `log_scope_levels` holds it (`main.zig`).
pub const default_log_scope_levels = [_]std.log.ScopeLevel{vulkan.default_log_scope_level};

pub fn GpuBackend(
    comptime gpu_config: config.GpuConfig,
) type {
    return union(config.GpuApi) {
        const VulkanBackend = switch (gpu_config.backend) {
            .vulkan => vulkan.Backend(gpu_config),
        };
        vulkan: VulkanBackend,

        const Self = @This();

        /// What `init` fails with: the backend's own start, what the window system says presenting
        /// needs, and an `EGG9_TRANSFER_QUEUE` that names no preference.
        pub const InitError = VulkanBackend.InitError || integration.VulkanWsiError || error{InvalidTransferQueuePreference};
        pub const ResizeSurfaceError = VulkanBackend.ResizeSurfaceError;
        pub const WaitIdleError = VulkanBackend.WaitIdleError;
        pub const BeginRenderingError = VulkanBackend.BeginRenderingError;
        pub const EndRenderingError = VulkanBackend.EndRenderingError;
        pub const FlushUploadsError = VulkanBackend.FlushUploadsError;
        pub const SubmitError = VulkanBackend.SubmitError;
        pub const PresentError = VulkanBackend.PresentError;

        pub fn init(
            allocator: std.mem.Allocator,
            bootstrap: Bootstrap,
            /// The window system it will present through, already started; `null` for headless.
            window_system: ?*WindowSystemBackend,
            environ: *std.process.Environ.Map,
        ) InitError!Self {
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
        pub fn resizeSurface(self: *Self, surface: Gpu.Surface.Handle, size: math.Size2Du) ResizeSurfaceError!void {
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

        pub fn waitIdle(self: *Self) WaitIdleError!void {
            return switch (self.*) {
                .vulkan => |*vulkan_backend| try vulkan_backend.waitIdle(),
            };
        }

        pub fn beginRendering(self: *Self) BeginRenderingError!core.rendering.Frame {
            return switch (self.*) {
                .vulkan => |*vulkan_backend| vulkan_backend.beginRendering(),
            };
        }

        pub fn endRendering(self: *Self) EndRenderingError!void {
            return switch (self.*) {
                .vulkan => |*vulkan_backend| try vulkan_backend.endRendering(),
            };
        }

        pub fn flushUploads(self: *Self) FlushUploadsError!void {
            return switch (self.*) {
                .vulkan => |*vulkan_backend| try vulkan_backend.flushUploads(),
            };
        }

        pub fn submit(self: *Self) SubmitError!void {
            switch (self.*) {
                .vulkan => |*vulkan_backend| try vulkan_backend.submit(),
            }
        }

        pub fn present(self: *Self) PresentError!void {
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

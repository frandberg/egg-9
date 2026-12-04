const std = @import("std");
const core = @import("core");
const config = @import("config");
const Device = @import("device/Device.zig");

const Gpu = core.Gpu;
const GpuConfig = config.GpuConfig;

/// How much the backend logs unless a program says otherwise: warnings and errors. Every line the
/// backend logs is under the `metal` scope, so a program's root shows more with
/// `.log_scope_levels = &.{.{ .scope = .metal, .level = .info }}` in its `std_options`.
pub const default_log_scope_level: std.log.ScopeLevel = .{ .scope = .metal, .level = .warn };

/// The Metal backend for `gpu_config`: its capabilities, frame depth and tables from the config.
pub fn Backend(comptime gpu_config: GpuConfig) type {
    if (!gpu_config.rendering and gpu_config.presentation) {
        @compileError("Metal presentation requires rendering to be enabled. Set config.gpu.rendering = true.");
    }
    if (gpu_config.max_frames_in_flight < 1 or gpu_config.max_frames_in_flight > 8) {
        @compileError("GpuConfig.max_frames_in_flight must be between 1 and 8.");
    }

    return struct {
        allocator: std.mem.Allocator,
        device: Device,

        const MetalBackend = @This();

        /// What `init` fails with: the device, and a global table it cannot hold or that holds nothing.
        pub const InitError = Device.InitError || error{ TextureTableTooLarge, SamplerTableTooLarge, GlobalTableEmpty };

        pub fn init(allocator: std.mem.Allocator) InitError!MetalBackend {
            var device = try Device.init();
            errdefer device.deinit();

            // Checked here, once, against what the device's argument buffers hold, so a table too large
            // is refused by name rather than failing where it is filled.
            if (gpu_config.max_textures == 0 or gpu_config.max_samplers == 0) return error.GlobalTableEmpty;
            const device_limits = device.limits();
            if (gpu_config.max_textures > device_limits.max_bindless_textures) return error.TextureTableTooLarge;
            if (gpu_config.max_samplers > device_limits.max_bindless_samplers) return error.SamplerTableTooLarge;

            return .{ .allocator = allocator, .device = device };
        }

        pub fn deinit(self: *MetalBackend) void {
            self.device.deinit();
        }

        pub fn limits(self: *const MetalBackend) Gpu.Limits {
            return self.device.limits();
        }
    };
}

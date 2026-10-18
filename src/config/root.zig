//! What a program builds in: its window system and its GPU, each optional, and their tuning. See
//! `Config.zig`.

const gpu = @import("gpu.zig");
const window_system = @import("window_system.zig");

pub const Config = @import("Config.zig");
pub const GpuApi = gpu.GpuApi;
pub const GpuConfig = gpu.GpuConfig;
pub const VulkanConfig = gpu.VulkanConfig;
pub const WindowSystemApi = window_system.WindowSystemApi;
pub const WindowSystemConfig = window_system.WindowSystemConfig;
pub const GlfwConfig = window_system.GlfwConfig;

test {
    _ = @import("Config.zig");
    _ = @import("gpu.zig");
    _ = @import("window_system.zig");
}

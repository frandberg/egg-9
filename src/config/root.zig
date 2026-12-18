//! What a program builds in: its window system, its GPU and its audio, each optional, and their
//! tuning. See `Config.zig`.

const gpu = @import("gpu.zig");
const window_system = @import("window_system.zig");
const audio = @import("audio.zig");

pub const Config = @import("Config.zig");
pub const GpuApi = gpu.GpuApi;
pub const GpuConfig = gpu.GpuConfig;
pub const WindowSystemApi = window_system.WindowSystemApi;
pub const WindowSystemConfig = window_system.WindowSystemConfig;
pub const AudioApi = audio.AudioApi;
pub const AudioConfig = audio.AudioConfig;

test {
    _ = @import("Config.zig");
    _ = @import("gpu.zig");
    _ = @import("window_system.zig");
    _ = @import("audio.zig");
}

//! Starting the backend against a real device: what `Backend.init` refuses, by name — each a device
//! of its own, unwound, the shared one untouched.

const std = @import("std");
const config = @import("config");
const harness = @import("harness.zig");
const Backend = @import("../backend.zig").Backend;
const Loader = @import("../device/Loader.zig");

/// `cfg`'s backend started on a library of its own, headless, expected to fail with `expected`.
fn expectInitError(expected: anyerror, comptime cfg: config.GpuConfig) !void {
    var environ = try std.testing.environ.createMap(std.testing.allocator);
    defer environ.deinit();
    var loader = Loader.init(.default, std.testing.allocator, environ.get("VULKAN_SDK")) catch return error.SkipZigTest;
    defer loader.deinit();
    try std.testing.expectError(expected, Backend(cfg).init(std.testing.allocator, loader, null, .dedicated));
}

fn withTables(comptime textures: u32, comptime samplers: u32) config.GpuConfig {
    var cfg = harness.headless(3);
    cfg.backend.vulkan.max_textures = textures;
    cfg.backend.vulkan.max_samplers = samplers;
    return cfg;
}

test "a global table larger than the device binds, or empty, is refused at start" {
    try expectInitError(error.TextureTableTooLarge, comptime withTables(std.math.maxInt(u32), 64));
    try expectInitError(error.SamplerTableTooLarge, comptime withTables(64, std.math.maxInt(u32)));
    try expectInitError(error.EmptyGlobalTable, comptime withTables(0, 64));
}

test "presenting with no window system to present through is refused at start" {
    const cfg = comptime cfg: {
        var cfg = harness.headless(3);
        cfg.presentation = true;
        break :cfg cfg;
    };
    try expectInitError(error.PresentationRequiresWindowSystemIntegration, cfg);
}

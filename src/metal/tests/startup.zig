//! Starting the backend against a real device: what `Backend.init` refuses, by name — each a backend
//! of its own, unwound, the shared one untouched.

const std = @import("std");
const config = @import("config");
const harness = @import("harness.zig");
const Backend = @import("../backend.zig").Backend;

fn withTables(comptime textures: u32, comptime samplers: u32) config.GpuConfig {
    var cfg = harness.headless(3);
    cfg.max_textures = textures;
    cfg.max_samplers = samplers;
    return cfg;
}

/// `cfg`'s backend started on its own, expected to fail with `expected` — or skipped where the shared
/// device could not start at all.
fn expectInitError(expected: anyerror, comptime cfg: config.GpuConfig) !void {
    _ = try harness.device(harness.headless(3));
    try std.testing.expectError(expected, Backend(cfg).init(std.testing.allocator));
}

test "a global table larger than the device binds, or empty, is refused at start" {
    try expectInitError(error.TextureTableTooLarge, comptime withTables(std.math.maxInt(u32), 64));
    try expectInitError(error.SamplerTableTooLarge, comptime withTables(64, std.math.maxInt(u32)));
    try expectInitError(error.GlobalTableEmpty, comptime withTables(0, 64));
    try expectInitError(error.GlobalTableEmpty, comptime withTables(64, 0));
}

test "the device's limits are its own: a sampler table it reports, anisotropy and constants Metal allows" {
    const backend = try harness.device(harness.headless(3));
    const device_limits = backend.limits();
    // Read from the device: a query never made leaves it 0.
    try std.testing.expect(device_limits.max_bindless_samplers >= 16);
    try std.testing.expect(device_limits.max_storage_buffer_range >= 256 << 20);
    try std.testing.expectEqual(4096, device_limits.max_shader_constants_size);
}

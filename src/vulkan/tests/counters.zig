//! Counters are not kept on Vulkan yet (`src/vulkan/CLAUDE.md`): the device says so, and every call
//! refuses by name rather than counting nothing.

const std = @import("std");
const Gpu = @import("core").Gpu;
const harness = @import("harness.zig");

test "counters are refused by name, and the device says it has none" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    try std.testing.expect(!gpu.limits().counters);
    try std.testing.expectError(error.CountersUnsupported, gpu.createCounters(.{ .count = 1 }));

    // A handle this device never made, as any would be.
    const never = Gpu.Counters.Handle.next();
    var out: [1]u32 = undefined;
    try std.testing.expectError(error.CountersNotFound, gpu.readCounters(never, &out));

    const frame = try backend.beginRendering();
    errdefer harness.abandonFrame(backend);
    try std.testing.expectError(error.CountersNotFound, (try frame.commandBuffer()).countersAddress(never));
    try backend.endRendering();
    try backend.submit();
}

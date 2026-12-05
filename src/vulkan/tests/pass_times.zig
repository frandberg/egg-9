//! Pass times are not recorded on Vulkan yet (`src/vulkan/CLAUDE.md`): the device says so, and every
//! call refuses by name rather than reading nothing.

const std = @import("std");
const math = @import("math");
const Gpu = @import("core").Gpu;
const harness = @import("harness.zig");

test "pass times are refused by name, and the device says it has none" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    try std.testing.expect(!gpu.limits().pass_times);
    try std.testing.expectError(error.PassTimesUnsupported, gpu.createPassTimes(.{ .count = 1 }));

    // A handle this device never made, as any would be.
    const never = Gpu.PassTimes.Handle.next();
    var out: [1]?std.Io.Duration = undefined;
    try std.testing.expectError(error.PassTimesNotFound, gpu.readPassTimes(never, &out));

    const size = math.Size2Du{ .width = 4, .height = 4 };
    const target = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = .r8g8b8a8_unorm } });
    defer gpu.destroyOffscreenTarget(target);
    const frame = try backend.beginRendering();
    errdefer harness.abandonFrame(backend);
    const cmd = try frame.commandBuffer();
    try std.testing.expectError(error.PassTimesNotFound, cmd.beginRenderPass(.{
        .color_attachments = &.{.{ .target = .{ .offscreen = target }, .clear_value = .{ .float = .{ 0, 0, 0, 1 } } }},
        .depth_stencil_attachment = null,
        .size = size,
        .timed = .{ .times = never, .index = 0 },
    }));
    try backend.endRendering();
    try backend.submit();
}

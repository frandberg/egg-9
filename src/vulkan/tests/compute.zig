//! Compute is not recorded on Vulkan yet (`src/vulkan/CLAUDE.md`): the device says so, and a pipeline,
//! a pass, an indirect draw and a buffer clear are refused by name rather than doing nothing.

const std = @import("std");
const gpu_parts = @import("gpu_parts");
const harness = @import("harness.zig");

test "compute, indirect draws and buffer clears are refused by name, and the device says it has none" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    try std.testing.expect(!gpu.limits().compute);
    const layout = try gpu.createPipelineLayout(.{});
    defer gpu.destroyPipelineLayout(layout);
    try std.testing.expectError(error.ComputeUnsupported, gpu.createComputePipeline(.{ .layout = layout, .shader = .{ .spirv = &gpu_parts.spirv.makeTestModule(.{ 64, 1, 1 }), .msl = "" } }));
    const frame = try backend.beginRendering();
    errdefer harness.abandonFrame(backend);
    const cmd = try frame.commandBuffer();
    try std.testing.expectError(error.ComputeUnsupported, cmd.beginComputePass(.{}));
    try std.testing.expectError(error.ComputePassInactive, cmd.dispatch(1, 1, 1));
    const buffer = try gpu.createStaticBuffer(.storage, 32);
    defer gpu.destroyBuffer(buffer);
    try std.testing.expectError(error.ComputeUnsupported, cmd.clearBuffer(buffer, 0, 32));
    try std.testing.expectError(error.ComputeUnsupported, cmd.drawIndirect(buffer, 0));
    try std.testing.expectError(error.ComputeUnsupported, cmd.drawIndexedIndirect(buffer, 0));
    try backend.endRendering();
    try backend.submit();
}

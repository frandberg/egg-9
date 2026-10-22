//! Offscreen targets against a real device: what creation refuses, by name, before any image is made.

const std = @import("std");
const harness = @import("harness.zig");

test "a stencil or depth-stencil target is refused at creation, sampled or not" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    const size: @import("math").Size2Du = .{ .width = 16, .height = 16 };

    // No pipeline can declare a stencil format, so a pass attaching either could draw nothing legal.
    try std.testing.expectError(error.StencilNotSupported, gpu.createOffscreenTarget(.{ .size = size, .format = .{ .stencil = .s8_uint } }));
    try std.testing.expectError(error.StencilNotSupported, gpu.createOffscreenTarget(.{ .size = size, .format = .{ .depth_stencil = .d24_unorm_s8_uint } }));
    try std.testing.expectError(error.StencilNotSupported, gpu.createOffscreenTarget(.{ .size = size, .format = .{ .depth_stencil = .d32_sfloat_s8_uint }, .sampled = true }));

    // Depth alone is supported, so the refusal is stencil's and not every non-colour format's.
    const depth = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .depth = .d32_sfloat } });
    gpu.destroyOffscreenTarget(depth);
}

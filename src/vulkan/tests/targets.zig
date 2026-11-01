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

test "a target of no pixels is refused at creation" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();

    try std.testing.expectError(error.InvalidOffscreenTargetSize, gpu.createOffscreenTarget(.{ .size = .{ .width = 0, .height = 16 }, .format = .{ .color = .r8g8b8a8_unorm } }));
    try std.testing.expectError(error.InvalidOffscreenTargetSize, gpu.createOffscreenTarget(.{ .size = .{ .width = 16, .height = 0 }, .format = .{ .color = .r8g8b8a8_unorm } }));
}

test "a pass refuses a target in the wrong slot, or of another size than the pass" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    const size: @import("math").Size2Du = .{ .width = 16, .height = 16 };

    const color = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = .r8g8b8a8_unorm } });
    defer gpu.destroyOffscreenTarget(color);
    const depth = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .depth = .d32_sfloat } });
    defer gpu.destroyOffscreenTarget(depth);

    const frame = try backend.beginRendering();
    defer harness.abandonFrame(backend);
    const cmd = try frame.commandBuffer();

    try std.testing.expectError(error.NotAColorAttachment, cmd.beginRenderPass(.{
        .color_attachments = &.{.{ .target = .{ .offscreen = depth }, .clear_value = null }},
        .depth_stencil_attachment = null,
        .size = size,
    }));
    try std.testing.expectError(error.NotADepthStencilAttachment, cmd.beginRenderPass(.{
        .color_attachments = &.{},
        .depth_stencil_attachment = .{ .target = .{ .offscreen = color } },
        .size = size,
    }));
    try std.testing.expectError(error.InvalidRenderPassSize, cmd.beginRenderPass(.{
        .color_attachments = &.{.{ .target = .{ .offscreen = color }, .clear_value = null }},
        .depth_stencil_attachment = null,
        .size = .{ .width = 8, .height = 16 },
    }));
}

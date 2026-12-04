//! Offscreen targets against a real device: what creation refuses, by name, before any image is made.

const std = @import("std");
const harness = @import("harness.zig");

test "a stencil or depth-stencil target is refused at creation, sampled or not" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    const size: @import("math").Size2Du = .{ .width = 16, .height = 16 };

    // No pipeline can declare a stencil format, so a pass attaching either could draw nothing legal.
    try std.testing.expectError(error.StencilUnsupported, gpu.createOffscreenTarget(.{ .size = size, .format = .{ .stencil = .s8_uint } }));
    try std.testing.expectError(error.StencilUnsupported, gpu.createOffscreenTarget(.{ .size = size, .format = .{ .depth_stencil = .d24_unorm_s8_uint } }));
    try std.testing.expectError(error.StencilUnsupported, gpu.createOffscreenTarget(.{ .size = size, .format = .{ .depth_stencil = .d32_sfloat_s8_uint }, .sampled = true }));

    // Depth alone is supported, so the refusal is stencil's and not every non-color format's.
    const depth = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .depth = .d32_sfloat } });
    gpu.destroyOffscreenTarget(depth);
}

test "a target of no pixels is refused at creation" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();

    try std.testing.expectError(error.OffscreenTargetSizeInvalid, gpu.createOffscreenTarget(.{ .size = .{ .width = 0, .height = 16 }, .format = .{ .color = .r8g8b8a8_unorm } }));
    try std.testing.expectError(error.OffscreenTargetSizeInvalid, gpu.createOffscreenTarget(.{ .size = .{ .width = 16, .height = 0 }, .format = .{ .color = .r8g8b8a8_unorm } }));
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

    try std.testing.expectError(error.TargetNotColorAttachment, cmd.beginRenderPass(.{
        .color_attachments = &.{.{ .target = .{ .offscreen = depth }, .clear_value = null }},
        .depth_stencil_attachment = null,
        .size = size,
    }));
    try std.testing.expectError(error.TargetNotDepthStencilAttachment, cmd.beginRenderPass(.{
        .color_attachments = &.{},
        .depth_stencil_attachment = .{ .target = .{ .offscreen = color } },
        .size = size,
    }));
    try std.testing.expectError(error.RenderPassSizeInvalid, cmd.beginRenderPass(.{
        .color_attachments = &.{.{ .target = .{ .offscreen = color }, .clear_value = null }},
        .depth_stencil_attachment = null,
        .size = .{ .width = 8, .height = 16 },
    }));
}

test "a 24-bit depth target, which Apple's GPUs lack, is refused by name" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    try std.testing.expectError(error.FormatNotSupported, gpu.createOffscreenTarget(.{ .size = .{ .width = 16, .height = 16 }, .format = .{ .depth = .x8_d24_unorm_pack32 } }));
}

/// A depth target written by a pass with no color attachment, then sampled by a later pass in the same
/// frame — a shadow map's life — over enough frames to come round every slot twice: each slot names
/// its own texture in the table, and every frame finishes.
fn expectDepthWrittenThenSampled(comptime frames: u32) !void {
    const backend = try harness.device(harness.headless(frames));
    const gpu = backend.gpuContext();
    const size: @import("math").Size2Du = .{ .width = 16, .height = 16 };

    const shadow = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .depth = .d32_sfloat }, .sampled = true });
    defer gpu.destroyOffscreenTarget(shadow);
    const color = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = .r8g8b8a8_unorm } });
    defer gpu.destroyOffscreenTarget(color);

    var seen: std.StaticBitSet(64) = .empty;
    for (0..2 * frames + 1) |_| {
        const frame = try backend.beginRendering();
        errdefer harness.abandonFrame(backend);
        const depth_pass = try frame.commandBuffer();
        try depth_pass.beginRenderPass(.{
            .color_attachments = &.{},
            .depth_stencil_attachment = .{ .target = .{ .offscreen = shadow } },
            .size = size,
        });
        depth_pass.endRenderPass();
        const lit_pass = try frame.commandBuffer();
        try lit_pass.beginRenderPass(.{
            .color_attachments = &.{.{ .target = .{ .offscreen = color }, .clear_value = .{ .float = .{ 0, 0, 0, 1 } } }},
            .depth_stencil_attachment = null,
            .sampled_targets = &.{shadow},
            .size = size,
        });
        seen.set(try lit_pass.offscreenTextureIndex(shadow));
        lit_pass.endRenderPass();
        try backend.endRendering();
        try backend.submit();
    }
    try backend.waitIdle();
    try std.testing.expectEqual(frames, seen.count());
}

test "a depth target written by a pass with no color, then sampled by the next, at each frame depth" {
    try expectDepthWrittenThenSampled(1);
    try expectDepthWrittenThenSampled(3);
}

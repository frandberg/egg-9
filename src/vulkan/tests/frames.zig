//! The frame loop, headless: offscreen-only frames across every slot, validation-clean, and what a
//! cancelled frame or a refused pass leaves behind.

const std = @import("std");
const math = @import("math");
const core = @import("core");
const harness = @import("harness.zig");

/// Enough frames to wrap every slot twice, each clearing a colour and a depth target — no window,
/// no swapchain. What is under test is the frame loop's own synchronisation: slot reuse waits on
/// the right ticket, attachments transition correctly from whatever layout the last frame left, and
/// none of it trips the validation layer (which fails the test through the runner's error log).
fn expectCleanOffscreenFrames(comptime frames: u32) !void {
    const backend = try harness.device(harness.headless(frames));
    const gpu = backend.gpuContext();

    const size = math.Size2Du{ .width = 16, .height = 16 };
    const color = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = .r8g8b8a8_unorm } });
    defer gpu.destroyOffscreenTarget(color);
    const depth = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .depth = .d32_sfloat } });
    defer gpu.destroyOffscreenTarget(depth);

    for (0..2 * frames + 1) |_| {
        const frame = try backend.beginRendering();
        errdefer harness.abandonFrame(backend);
        const cmd = try frame.commandBuffer();
        try cmd.beginRenderPass(.{
            .color_attachments = &.{.{ .target = .{ .offscreen = color }, .clear_value = .{ .float = .{ 0.25, 0.5, 0.75, 1 } } }},
            .depth_stencil_attachment = .{ .target = .{ .offscreen = depth } },
            .size = size,
        });
        cmd.endRenderPass();
        try backend.endRendering();
        try backend.submit();
    }
    try backend.waitIdle();
}

test "offscreen frames run headless and validation-clean" {
    try expectCleanOffscreenFrames(1);
    try expectCleanOffscreenFrames(3);
}

test "a scissor is accepted inside a render pass and a negative origin is rejected" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();

    const size = math.Size2Du{ .width = 16, .height = 16 };
    const color = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = .r8g8b8a8_unorm } });
    defer gpu.destroyOffscreenTarget(color);

    const frame = try backend.beginRendering();
    errdefer harness.abandonFrame(backend);
    const cmd = try frame.commandBuffer();

    // Outside a pass there is no viewport to clip against.
    try std.testing.expectError(error.NoActiveRenderPass, cmd.setScissor(.{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 4, .height = 4 } }));

    try cmd.beginRenderPass(.{
        .color_attachments = &.{.{ .target = .{ .offscreen = color }, .clear_value = .{ .float = .{ 0, 0, 0, 1 } } }},
        .depth_stencil_attachment = null,
        .size = size,
    });
    try cmd.setScissor(.{ .origin = .{ .x = 4, .y = 4 }, .size = .{ .width = 8, .height = 8 } });
    // Past the attachment's edge is legal — it clips there.
    try cmd.setScissor(.{ .origin = .{ .x = 8, .y = 8 }, .size = .{ .width = 64, .height = 64 } });
    try std.testing.expectError(error.InvalidScissor, cmd.setScissor(.{ .origin = .{ .x = -1, .y = 0 }, .size = .{ .width = 4, .height = 4 } }));
    cmd.endRenderPass();

    try backend.endRendering();
    try backend.submit();
    try backend.waitIdle();
}

test "a cancelled frame leaves its targets as the last submitted frame left them" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();

    const size = math.Size2Du{ .width = 16, .height = 16 };
    const color = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = .r8g8b8a8_unorm } });
    defer gpu.destroyOffscreenTarget(color);
    const pass: core.rendering.RenderPass.Desc = .{
        .color_attachments = &.{.{ .target = .{ .offscreen = color }, .clear_value = .{ .float = .{ 0, 0, 0, 1 } } }},
        .depth_stencil_attachment = null,
        .size = size,
    };

    {
        const frame = try backend.beginRendering();
        errdefer harness.abandonFrame(backend);
        const cmd = try frame.commandBuffer();
        try cmd.beginRenderPass(pass);
        cmd.endRenderPass();
        try backend.endRendering();
    }
    const slot = backend.render_ctx.frames_submitted % 3;
    backend.cancelFrame();
    // Nothing the cancelled frame recorded ran, so the image is still in no layout at all.
    try std.testing.expectEqual(.undefined, backend.resource_manager.getOffscreenTarget(color).?.imageForFrame(slot).last_usage);

    // The next frame lands on the same slot and must transition from what the device really holds;
    // tracked as an attachment, it would skip the barrier and the validation layer would see a pass
    // over an image still in an undefined layout.
    const frame = try backend.beginRendering();
    errdefer harness.abandonFrame(backend);
    const cmd = try frame.commandBuffer();
    try cmd.beginRenderPass(pass);
    cmd.endRenderPass();
    try backend.endRendering();
    try backend.submit();
    try backend.waitIdle();
}

test "a refused render pass records nothing for the targets it named" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();

    const size = math.Size2Du{ .width = 16, .height = 16 };
    const sampled = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = .r8g8b8a8_unorm }, .sampled = true });
    defer gpu.destroyOffscreenTarget(sampled);
    const color = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = .r8g8b8a8_unorm }, .sampled = true });
    defer gpu.destroyOffscreenTarget(color);

    const frame = try backend.beginRendering();
    defer harness.abandonFrame(backend);
    const slot = backend.render_ctx.frame_ctx_idx.?;
    const cmd = try frame.commandBuffer();

    // `sampled` is listed first, so a pass that transitions as it checks would move it to
    // `shader_read` before finding that `color` is both read and written.
    try std.testing.expectError(error.TargetIsBothAttachmentAndSampled, cmd.beginRenderPass(.{
        .color_attachments = &.{.{ .target = .{ .offscreen = color }, .clear_value = null }},
        .depth_stencil_attachment = null,
        .size = size,
        .sampled_targets = &.{ sampled, color },
    }));
    try std.testing.expectEqual(.undefined, backend.resource_manager.getOffscreenTarget(sampled).?.imageForFrame(slot).last_usage);
    try std.testing.expectEqual(.undefined, backend.resource_manager.getOffscreenTarget(color).?.imageForFrame(slot).last_usage);
}

test "a second frame or pass begun inside one is refused" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();

    const size = math.Size2Du{ .width = 8, .height = 8 };
    const color = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = .r8g8b8a8_unorm } });
    defer gpu.destroyOffscreenTarget(color);
    const pass: core.rendering.RenderPass.Desc = .{
        .color_attachments = &.{.{ .target = .{ .offscreen = color }, .clear_value = .{ .float = .{ 0, 0, 0, 1 } } }},
        .depth_stencil_attachment = null,
        .size = size,
    };

    const frame = try backend.beginRendering();
    defer harness.abandonFrame(backend);
    try std.testing.expectError(error.FrameAlreadyActive, backend.beginRendering());
    const cmd = try frame.commandBuffer();
    try cmd.beginRenderPass(pass);
    try std.testing.expectError(error.RenderPassAlreadyActive, cmd.beginRenderPass(pass));
    cmd.endRenderPass();
}

//! The frame loop, headless: offscreen-only frames across every slot, validation-clean, and what a
//! canceled frame or a refused pass leaves behind.

const std = @import("std");
const math = @import("math");
const core = @import("core");
const harness = @import("harness.zig");

/// Enough frames to wrap every slot twice, each clearing a color and a depth target — no window, no
/// layer. What is under test is the frame loop's own synchronization: slot reuse waits on the right
/// ticket, and every frame's command buffers commit and finish.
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

test "offscreen frames run headless, every slot reused" {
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
    try std.testing.expectError(error.RenderPassInactive, cmd.setScissor(.{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 4, .height = 4 } }));

    try cmd.beginRenderPass(.{
        .color_attachments = &.{.{ .target = .{ .offscreen = color }, .clear_value = .{ .float = .{ 0, 0, 0, 1 } } }},
        .depth_stencil_attachment = null,
        .size = size,
    });
    try cmd.setScissor(.{ .origin = .{ .x = 4, .y = 4 }, .size = .{ .width = 8, .height = 8 } });
    // Past the attachment's edge is legal — it clips there.
    try cmd.setScissor(.{ .origin = .{ .x = 8, .y = 8 }, .size = .{ .width = 64, .height = 64 } });
    try std.testing.expectError(error.ScissorInvalid, cmd.setScissor(.{ .origin = .{ .x = -1, .y = 0 }, .size = .{ .width = 4, .height = 4 } }));
    cmd.endRenderPass();

    try backend.endRendering();
    try backend.submit();
    try backend.waitIdle();
}

test "a canceled frame leaves its targets as the last submitted frame left them" {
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
    // Nothing the canceled frame recorded ran, so the slot's texture holds nothing drawn: a readback
    // of it is refused rather than copying undefined texels.
    try std.testing.expect(!backend.resources.getOffscreenTarget(color).?.rendered[slot]);

    // The next frame lands on the same slot and draws it as any frame does.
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
    const slot = backend.render_ctx.current.?;
    const cmd = try frame.commandBuffer();

    // `color` is checked after `sampled` is listed, so a pass that recorded as it checked would have
    // named its targets before finding that `color` is both read and written.
    try std.testing.expectError(error.TargetIsBothAttachmentAndSampled, cmd.beginRenderPass(.{
        .color_attachments = &.{.{ .target = .{ .offscreen = color }, .clear_value = null }},
        .depth_stencil_attachment = null,
        .size = size,
        .sampled_targets = &.{ sampled, color },
    }));
    try std.testing.expect(!backend.resources.getOffscreenTarget(sampled).?.rendered[slot]);
    try std.testing.expect(!backend.resources.getOffscreenTarget(color).?.rendered[slot]);
    try std.testing.expectEqual(null, backend.render_ctx.recorders.items[0].pass);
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

// A program may run thousands of frames that draw nothing — a headless run drawing only its captures —
// while it makes, uploads and destroys resources: what it destroyed and the staging its uploads used
// are freed once their uploads have run, with no frame begun or submitted. Waiting for a frame here
// would keep every destroyed texture's element and every staging buffer until the next drawn frame.
test "what is destroyed and staged between frames is freed without a frame" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    try backend.waitIdle();
    const frames_submitted = backend.render_ctx.frames_submitted;

    const texels: [4 * 4 * 4]u8 = @splat(0x80);
    for (0..2000) |_| {
        const texture = try gpu.createTexture(.{ .size = .{ .width = 4, .height = 4 }, .format = .r8g8b8a8_unorm });
        try gpu.uploadTextureSlice(texture, .{ .width = 4, .height = 4 }, &texels);
        const buffer = try gpu.createStaticBuffer(.storage, texels.len);
        try gpu.uploadBufferSlice(u8, buffer, 0, &texels);
        try backend.flushUploads();
        gpu.destroyTexture(texture);
        gpu.destroyBuffer(buffer);
    }
    try std.testing.expectEqual(frames_submitted, backend.render_ctx.frames_submitted);

    // Once the uploads have run, the next destroy frees everything before it, and the next write's
    // staging every staging buffer before it — still with no frame.
    try backend.transfer.waitIdle();
    const last = try gpu.createTexture(.{ .size = .{ .width = 4, .height = 4 }, .format = .r8g8b8a8_unorm });
    try gpu.uploadTextureSlice(last, .{ .width = 4, .height = 4 }, &texels);
    try std.testing.expectEqual(@as(usize, 0), backend.transfer_ctx.in_flight.items.len);
    try backend.flushUploads();
    try backend.transfer.waitIdle();
    gpu.destroyTexture(last);
    try std.testing.expectEqual(@as(usize, 0), backend.resources.retired.entries.items.len);
    try std.testing.expectEqual(frames_submitted, backend.render_ctx.frames_submitted);
}

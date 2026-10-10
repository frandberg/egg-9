//! The frame loop, headless: offscreen-only frames across every slot, validation-clean.

const std = @import("std");
const math = @import("math");
const gpu = @import("harness.zig");

/// Enough frames to wrap every slot twice, each clearing a colour and a depth target — no window,
/// no swapchain. What is under test is the frame loop's own synchronisation: slot reuse waits on
/// the right ticket, attachments transition correctly from whatever layout the last frame left, and
/// none of it trips the validation layer (which fails the test through the runner's error log).
fn expectCleanOffscreenFrames(comptime frames: u32) !void {
    const backend = try gpu.device(gpu.headless(frames));
    const graphics = backend.graphicsContext();

    const size = math.Size2Du{ .width = 16, .height = 16 };
    const color = try graphics.createOffscreenTarget(.{ .size = size, .format = .{ .color = .r8g8b8a8_unorm } });
    defer graphics.destroyOffscreenTarget(color);
    const depth = try graphics.createOffscreenTarget(.{ .size = size, .format = .{ .depth = .d32_sfloat } });
    defer graphics.destroyOffscreenTarget(depth);

    for (0..2 * frames + 1) |_| {
        const frame = try backend.beginRendering();
        errdefer gpu.abandonFrame(backend);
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

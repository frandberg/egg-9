//! `CommandBuffer.copyOffscreenTargetToBuffer` and `Context.readbackBytes`: the right slot's image,
//! exact bytes, and the refusals.

const std = @import("std");
const math = @import("math");
const Gfx = @import("core").Graphics;
const gpu = @import("harness.zig");

/// Each frame clears a readable target to its own colour, copies it out, and reads it back. Every
/// channel is a whole number of 255ths, so the clear converts back to exactly that byte on any
/// driver and the comparison needs no tolerance.
///
/// At depth 3 this is what pins the copy to the *recording frame's* image: a copy that always took
/// slot 0 would hand frame 1 the colour frame 0 cleared.
fn expectReadbackOfEachFrame(comptime frames: u32) !void {
    const backend = try gpu.device(gpu.headless(frames));
    const graphics = backend.graphicsContext();

    const size = math.Size2Du{ .width = 4, .height = 2 };
    const format = Gfx.Format{ .color = .r8g8b8a8_unorm };
    const target = try graphics.createOffscreenTarget(.{ .size = size, .format = format, .readable = true });
    defer graphics.destroyOffscreenTarget(target);
    const readback = try graphics.createReadbackBuffer(Gfx.OffscreenTarget.readbackSize(size, format).?);
    defer graphics.destroyBuffer(readback);

    const palette = [_][4]u8{ .{ 255, 0, 51, 255 }, .{ 0, 153, 255, 0 }, .{ 51, 51, 204, 255 }, .{ 102, 0, 0, 153 } };
    for (0..2 * frames + 1) |frame_number| {
        const expected = palette[frame_number % palette.len];
        var clear: [4]f32 = undefined;
        for (&clear, expected) |*channel, byte| channel.* = @as(f32, @floatFromInt(byte)) / 255.0;

        const frame = try backend.beginRendering();

        errdefer gpu.abandonFrame(backend);
        const cmd = try frame.commandBuffer();
        try cmd.beginRenderPass(.{
            .color_attachments = &.{.{ .target = .{ .offscreen = target }, .clear_value = .{ .float = clear } }},
            .depth_stencil_attachment = null,
            .size = size,
        });
        cmd.endRenderPass();
        try cmd.copyOffscreenTargetToBuffer(target, readback);
        try backend.endRendering();
        try backend.submit();

        const bytes = try graphics.readbackBytes(readback);
        for (0..size.width * size.height) |texel| {
            std.testing.expectEqualSlices(u8, &expected, bytes[texel * 4 ..][0..4]) catch |err| {
                std.debug.print("depth {}, frame {}, texel {}\n", .{ frames, frame_number, texel });
                return err;
            };
        }
    }
}

test "a readback copies the recording frame's own image" {
    try expectReadbackOfEachFrame(1);
    try expectReadbackOfEachFrame(3);
}

test "a readback refuses what it cannot copy" {
    const backend = try gpu.device(gpu.headless(3));
    const graphics = backend.graphicsContext();

    const size = math.Size2Du{ .width = 4, .height = 4 };
    const format = Gfx.Format{ .color = .r8g8b8a8_unorm };
    try std.testing.expectError(error.ReadbackFormatUnsupported, graphics.createOffscreenTarget(.{
        .size = size,
        .format = .{ .depth = .d32_sfloat },
        .readable = true,
    }));

    const unreadable = try graphics.createOffscreenTarget(.{ .size = size, .format = format });
    defer graphics.destroyOffscreenTarget(unreadable);
    const target = try graphics.createOffscreenTarget(.{ .size = size, .format = format, .readable = true });
    defer graphics.destroyOffscreenTarget(target);
    const small = try graphics.createReadbackBuffer(4);
    defer graphics.destroyBuffer(small);
    const readback = try graphics.createReadbackBuffer(Gfx.OffscreenTarget.readbackSize(size, format).?);
    defer graphics.destroyBuffer(readback);
    const not_readback = try graphics.createStaticBuffer(.vertex, 64);
    defer graphics.destroyBuffer(not_readback);

    const frame = try backend.beginRendering();

    errdefer gpu.abandonFrame(backend);
    const cmd = try frame.commandBuffer();
    try std.testing.expectError(error.OffscreenTargetNotReadable, cmd.copyOffscreenTargetToBuffer(unreadable, readback));
    try std.testing.expectError(error.OffscreenTargetNeverRendered, cmd.copyOffscreenTargetToBuffer(target, readback));
    try cmd.beginRenderPass(.{
        .color_attachments = &.{.{ .target = .{ .offscreen = target }, .clear_value = .{ .float = .{ 0, 0, 0, 1 } } }},
        .depth_stencil_attachment = null,
        .size = size,
    });
    try std.testing.expectError(error.RenderPassStillActive, cmd.copyOffscreenTargetToBuffer(target, readback));
    cmd.endRenderPass();
    try std.testing.expectError(error.ReadbackBufferTooSmall, cmd.copyOffscreenTargetToBuffer(target, small));
    try std.testing.expectError(error.BufferNotReadable, cmd.copyOffscreenTargetToBuffer(target, not_readback));
    try backend.endRendering();
    try backend.submit();
    try std.testing.expectError(error.BufferNotReadable, graphics.readbackBytes(not_readback));
}

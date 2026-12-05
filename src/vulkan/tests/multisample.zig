//! Targets of four samples: drawn into, resolved into a target of one, and every refusal by name.

const std = @import("std");
const math = @import("math");
const Gpu = @import("core").Gpu;
const harness = @import("harness.zig");

// A clear of four samples resolves to the clear itself: every sample holds it, so their average is
// it exactly. Each channel is a whole number of 255ths, so the bytes compare with no tolerance — and
// a pass that resolved nothing leaves the target never rendered, which the copy refuses.
test "a multisampled target resolves into a target of one sample" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();

    const size = math.Size2Du{ .width = 4, .height = 2 };
    const format = Gpu.Format{ .color = .r8g8b8a8_unorm };
    const samples = try gpu.createOffscreenTarget(.{ .size = size, .format = format, .samples = .four });
    defer gpu.destroyOffscreenTarget(samples);
    const resolved = try gpu.createOffscreenTarget(.{ .size = size, .format = format, .readable = true });
    defer gpu.destroyOffscreenTarget(resolved);
    const depth_samples = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .depth = .d32_sfloat }, .samples = .four });
    defer gpu.destroyOffscreenTarget(depth_samples);
    const depth = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .depth = .d32_sfloat } });
    defer gpu.destroyOffscreenTarget(depth);
    const readback = try gpu.createReadbackBuffer(Gpu.OffscreenTarget.computeReadbackSize(size, format).?);
    defer gpu.destroyBuffer(readback);

    const expected = [4]u8{ 51, 153, 255, 102 };
    var clear: [4]f32 = undefined;
    for (&clear, expected) |*channel, byte| channel.* = @as(f32, @floatFromInt(byte)) / 255.0;

    const frame = try backend.beginRendering();
    errdefer harness.abandonFrame(backend);
    const cmd = try frame.commandBuffer();
    try cmd.beginRenderPass(.{
        .color_attachments = &.{.{ .target = .{ .offscreen = samples }, .clear_value = .{ .float = clear }, .resolve = .{ .offscreen = resolved } }},
        .depth_stencil_attachment = .{ .target = .{ .offscreen = depth_samples }, .resolve = .{ .offscreen = depth } },
        .size = size,
    });
    cmd.endRenderPass();
    // The resolved depth attached and loaded by a pass of one sample: its barrier out of the resolve
    // is the validation layer's to check.
    try cmd.beginRenderPass(.{
        .color_attachments = &.{.{ .target = .{ .offscreen = resolved }, .clear_value = null }},
        .depth_stencil_attachment = .{ .target = .{ .offscreen = depth }, .clear_value = null },
        .size = size,
    });
    cmd.endRenderPass();
    try cmd.copyOffscreenTargetToBuffer(resolved, readback);
    try backend.endRendering();
    try backend.submit();

    const bytes = try gpu.readbackBytes(readback);
    for (0..size.width * size.height) |texel| try std.testing.expectEqualSlices(u8, &expected, bytes[texel * 4 ..][0..4]);
}

test "a multisampled target is never read" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();

    const size = math.Size2Du{ .width = 4, .height = 4 };
    try std.testing.expectError(error.MultisampledReadUnsupported, gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = .r8g8b8a8_unorm }, .samples = .four, .sampled = true }));
    try std.testing.expectError(error.MultisampledReadUnsupported, gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = .r8g8b8a8_unorm }, .samples = .four, .readable = true }));
    try std.testing.expectError(error.MultisampledReadUnsupported, gpu.createOffscreenTarget(.{ .size = size, .format = .{ .depth = .d32_sfloat }, .samples = .four, .sampled = true }));
}

test "a pass refuses attachments of different samples and a resolve that cannot take them" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();

    const size = math.Size2Du{ .width = 4, .height = 4 };
    const color = Gpu.Format{ .color = .r8g8b8a8_unorm };
    const depth = Gpu.Format{ .depth = .d32_sfloat };
    const color_four = try gpu.createOffscreenTarget(.{ .size = size, .format = color, .samples = .four });
    defer gpu.destroyOffscreenTarget(color_four);
    const color_four_other = try gpu.createOffscreenTarget(.{ .size = size, .format = color, .samples = .four });
    defer gpu.destroyOffscreenTarget(color_four_other);
    const color_one = try gpu.createOffscreenTarget(.{ .size = size, .format = color });
    defer gpu.destroyOffscreenTarget(color_one);
    const color_one_other = try gpu.createOffscreenTarget(.{ .size = size, .format = color });
    defer gpu.destroyOffscreenTarget(color_one_other);
    const color_one_float = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = .r16g16b16a16_sfloat } });
    defer gpu.destroyOffscreenTarget(color_one_float);
    const color_one_small = try gpu.createOffscreenTarget(.{ .size = .{ .width = 2, .height = 2 }, .format = color });
    defer gpu.destroyOffscreenTarget(color_one_small);
    const depth_one = try gpu.createOffscreenTarget(.{ .size = size, .format = depth });
    defer gpu.destroyOffscreenTarget(depth_one);

    const frame = try backend.beginRendering();
    errdefer harness.abandonFrame(backend);
    const cmd = try frame.commandBuffer();
    const black: @import("core").rendering.RenderPass.ColorClearValue = .{ .float = .{ 0, 0, 0, 1 } };
    try std.testing.expectError(error.RenderPassSamplesInvalid, cmd.beginRenderPass(.{
        .color_attachments = &.{.{ .target = .{ .offscreen = color_four }, .clear_value = black }},
        .depth_stencil_attachment = .{ .target = .{ .offscreen = depth_one } },
        .size = size,
    }));
    try std.testing.expectError(error.RenderPassSamplesInvalid, cmd.beginRenderPass(.{
        .color_attachments = &.{
            .{ .target = .{ .offscreen = color_one }, .clear_value = black },
            .{ .target = .{ .offscreen = color_four }, .clear_value = black },
        },
        .depth_stencil_attachment = null,
        .size = size,
    }));
    // A resolve of what has one sample, into what has four, of another format or size, or of another kind.
    const refused = [_]struct { target: Gpu.OffscreenTarget.Handle, resolve: Gpu.OffscreenTarget.Handle }{
        .{ .target = color_one, .resolve = color_one_other },
        .{ .target = color_four, .resolve = color_four_other },
        .{ .target = color_four, .resolve = color_one_float },
        .{ .target = color_four, .resolve = color_one_small },
        .{ .target = color_four, .resolve = depth_one },
    };
    for (refused, 0..) |case, index| {
        std.testing.expectError(error.ResolveTargetInvalid, cmd.beginRenderPass(.{
            .color_attachments = &.{.{ .target = .{ .offscreen = case.target }, .clear_value = black, .resolve = .{ .offscreen = case.resolve } }},
            .depth_stencil_attachment = null,
            .size = size,
        })) catch |err| {
            std.debug.print("case {}\n", .{index});
            return err;
        };
    }
    // A resolve target is an attachment: sampling it in the same pass is refused as any attachment's is.
    try std.testing.expectError(error.TargetIsBothAttachmentAndSampled, cmd.beginRenderPass(.{
        .color_attachments = &.{.{ .target = .{ .offscreen = color_four }, .clear_value = black, .resolve = .{ .offscreen = color_one } }},
        .depth_stencil_attachment = null,
        .sampled_targets = &.{color_one},
        .size = size,
    }));
    try backend.endRendering();
    try backend.submit();
}

//! `CommandBuffer.copyOffscreenTargetToBuffer`, `copySurfaceToBuffer` and `Context.readbackBytes`: the
//! right slot's image, what a frame presents, exact bytes, and the refusals.

const std = @import("std");
const darwin = @import("darwin");
const math = @import("math");
const Gpu = @import("core").Gpu;
const harness = @import("harness.zig");

const quartzcore = darwin.quartzcore;
const objc = darwin.objc;

/// Each frame clears a readable target to its own color, copies it out, and reads it back. Every
/// channel is a whole number of 255ths, so the clear converts back to exactly that byte on any
/// driver and the comparison needs no tolerance.
///
/// At depth 3 this is what pins the copy to the *recording frame's* image: a copy that always took
/// slot 0 would hand frame 1 the color frame 0 cleared.
fn expectReadbackOfEachFrame(comptime frames: u32) !void {
    const backend = try harness.device(harness.headless(frames));
    const gpu = backend.gpuContext();

    const size = math.Size2Du{ .width = 4, .height = 2 };
    const format = Gpu.Format{ .color = .r8g8b8a8_unorm };
    const target = try gpu.createOffscreenTarget(.{ .size = size, .format = format, .readable = true });
    defer gpu.destroyOffscreenTarget(target);
    const readback = try gpu.createReadbackBuffer(Gpu.OffscreenTarget.computeReadbackSize(size, format).?);
    defer gpu.destroyBuffer(readback);

    const palette = [_][4]u8{ .{ 255, 0, 51, 255 }, .{ 0, 153, 255, 0 }, .{ 51, 51, 204, 255 }, .{ 102, 0, 0, 153 } };
    for (0..2 * frames + 1) |frame_number| {
        const expected = palette[frame_number % palette.len];
        var clear: [4]f32 = undefined;
        for (&clear, expected) |*channel, byte| channel.* = @as(f32, @floatFromInt(byte)) / 255.0;

        const frame = try backend.beginRendering();

        errdefer harness.abandonFrame(backend);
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

        const bytes = try gpu.readbackBytes(readback);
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
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();

    const size = math.Size2Du{ .width = 4, .height = 4 };
    const format = Gpu.Format{ .color = .r8g8b8a8_unorm };
    try std.testing.expectError(error.ReadbackFormatUnsupported, gpu.createOffscreenTarget(.{
        .size = size,
        .format = .{ .depth = .d32_sfloat },
        .readable = true,
    }));

    const unreadable = try gpu.createOffscreenTarget(.{ .size = size, .format = format });
    defer gpu.destroyOffscreenTarget(unreadable);
    const target = try gpu.createOffscreenTarget(.{ .size = size, .format = format, .readable = true });
    defer gpu.destroyOffscreenTarget(target);
    const small = try gpu.createReadbackBuffer(4);
    defer gpu.destroyBuffer(small);
    const readback = try gpu.createReadbackBuffer(Gpu.OffscreenTarget.computeReadbackSize(size, format).?);
    defer gpu.destroyBuffer(readback);
    const not_readback = try gpu.createStaticBuffer(.vertex, 64);
    defer gpu.destroyBuffer(not_readback);

    const frame = try backend.beginRendering();

    errdefer harness.abandonFrame(backend);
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
    try std.testing.expectError(error.BufferNotReadable, gpu.readbackBytes(not_readback));
}

/// A surface on a layer no window shows, adopted by `backend` as a window's is, its drawables asked of
/// the layer by `handNext` where a display link would hand them over.
fn TestSurface(comptime Backend: type) type {
    return struct {
        const Self = @This();
        backend: *Backend,
        layer: *quartzcore.MetalLayer,
        handle: Gpu.Surface.Handle,

        fn init(backend: *Backend, size: math.Size2Du) !Self {
            const layer = quartzcore.MetalLayer.new();
            errdefer layer.release();
            const handle = Gpu.Surface.Handle.next();
            try backend.adoptSurface(layer, size, handle);
            return .{ .backend = backend, .layer = layer, .handle = handle };
        }

        fn deinit(self: Self) void {
            self.backend.destroySurface(self.handle);
            self.layer.release();
        }

        /// The layer's next drawable, handed over for the next frame.
        fn handNext(self: Self) !void {
            const pool = objc.autoreleasePoolPush();
            defer objc.autoreleasePoolPop(pool);
            const drawable = self.layer.nextDrawable() orelse return error.DrawableUnavailable;
            try self.backend.handDrawable(self.handle, drawable);
        }
    };
}

/// The clear, in linear color, that a surface stores as `encoded`, its sRGB bytes: each color channel
/// through the sRGB curve's inverse, alpha as it is.
fn linearClear(encoded: [4]u8) [4]f32 {
    var clear: [4]f32 = undefined;
    for (clear[0..3], encoded[0..3]) |*channel, byte| {
        const value = @as(f64, @floatFromInt(byte)) / 255.0;
        channel.* = @floatCast(if (value <= 0.04045) value / 12.92 else std.math.pow(f64, (value + 0.055) / 1.055, 2.4));
    }
    clear[3] = @as(f32, @floatFromInt(encoded[3])) / 255.0;
    return clear;
}

// A surface is `b8g8r8a8_srgb`: what it presents is read back in that order and encoding, and
// `rgba8Order` puts it in RGBA. The first color's red is 188 encoded, which is linear
// ((188/255 + 0.055) / 1.055)^2.4 = (0.75095)^2.4 = 0.50289: a copy of unencoded color would read 128
// there, and one in RGBA order would put 255, its blue, first. Its alpha, 128, is stored as it is. Each
// frame clears to a color of its own, so a copy of another frame's drawable shows as well.
test "a frame's surface is read back as presented: in its own order, sRGB-encoded, every pixel" {
    const Backend = @import("../backend.zig").Backend(harness.presenting(3));
    const backend = try harness.device(harness.presenting(3));
    const gpu = backend.gpuContext();

    const size = math.Size2Du{ .width = 7, .height = 3 };
    const surface = try TestSurface(Backend).init(backend, size);
    defer surface.deinit();
    const format = try gpu.surfaceFormat(surface.handle);
    try std.testing.expectEqual(Gpu.Format.Color.b8g8r8a8_srgb, format);
    const readback = try gpu.createReadbackBuffer(Gpu.OffscreenTarget.computeReadbackSize(try gpu.surfaceSize(surface.handle), .{ .color = format }).?);
    defer gpu.destroyBuffer(readback);

    // RGBA, encoded; the bytes read back are BGRA.
    const palette = [_][4]u8{ .{ 188, 64, 255, 128 }, .{ 0, 255, 51, 255 }, .{ 255, 188, 0, 64 } };
    for (palette) |rgba| {
        try surface.handNext();
        const frame = try backend.beginRendering();
        errdefer harness.abandonFrame(backend);
        const cmd = try frame.commandBuffer();
        try cmd.beginRenderPass(.{
            .color_attachments = &.{.{ .target = .{ .surface = surface.handle }, .clear_value = .{ .float = linearClear(rgba) } }},
            .depth_stencil_attachment = null,
            .size = size,
        });
        cmd.endRenderPass();
        try cmd.copySurfaceToBuffer(surface.handle, readback);
        try backend.endRendering();
        try backend.submit();
        try std.testing.expect(try backend.present());

        const bytes = try gpu.readbackBytes(readback);
        const order = format.rgba8Order().?;
        for (0..size.width * size.height) |texel| {
            const read = bytes[texel * 4 ..][0..4];
            try std.testing.expectEqualSlices(u8, &.{ rgba[2], rgba[1], rgba[0], rgba[3] }, read);
            try std.testing.expectEqualSlices(u8, &rgba, &.{ read[order[0]], read[order[1]], read[order[2]], read[order[3]] });
        }
    }
}

test "a surface's readback refuses what it cannot copy" {
    const Backend = @import("../backend.zig").Backend(harness.presenting(3));
    const backend = try harness.device(harness.presenting(3));
    const gpu = backend.gpuContext();

    const size = math.Size2Du{ .width = 4, .height = 4 };
    const surface = try TestSurface(Backend).init(backend, size);
    defer surface.deinit();
    const readback = try gpu.createReadbackBuffer(Gpu.OffscreenTarget.computeReadbackSize(size, .{ .color = try gpu.surfaceFormat(surface.handle) }).?);
    defer gpu.destroyBuffer(readback);
    const small = try gpu.createReadbackBuffer(4);
    defer gpu.destroyBuffer(small);
    const not_readback = try gpu.createStaticBuffer(.vertex, 64);
    defer gpu.destroyBuffer(not_readback);

    // No drawable handed over: the frame shows nothing on the surface, so there is nothing to copy.
    {
        const frame = try backend.beginRendering();
        errdefer harness.abandonFrame(backend);
        const cmd = try frame.commandBuffer();
        try std.testing.expectError(error.AttachmentUnavailable, cmd.copySurfaceToBuffer(surface.handle, readback));
        try std.testing.expectError(error.SurfaceMissing, cmd.copySurfaceToBuffer(Gpu.Surface.Handle.next(), readback));
        try backend.endRendering();
        try backend.submit();
    }

    try surface.handNext();
    const frame = try backend.beginRendering();
    errdefer harness.abandonFrame(backend);
    const cmd = try frame.commandBuffer();
    try std.testing.expectError(error.SurfaceNeverRendered, cmd.copySurfaceToBuffer(surface.handle, readback));
    try cmd.beginRenderPass(.{
        .color_attachments = &.{.{ .target = .{ .surface = surface.handle }, .clear_value = .{ .float = .{ 0, 0, 0, 1 } } }},
        .depth_stencil_attachment = null,
        .size = size,
    });
    try std.testing.expectError(error.RenderPassStillActive, cmd.copySurfaceToBuffer(surface.handle, readback));
    cmd.endRenderPass();
    try std.testing.expectError(error.ReadbackBufferTooSmall, cmd.copySurfaceToBuffer(surface.handle, small));
    try std.testing.expectError(error.BufferNotReadable, cmd.copySurfaceToBuffer(surface.handle, not_readback));
    try cmd.copySurfaceToBuffer(surface.handle, readback);
    try backend.endRendering();
    try backend.submit();
}

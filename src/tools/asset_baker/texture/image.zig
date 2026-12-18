//! An image file decoded to tight rows of bytes, top row first: what a texture is baked from
//! (`texture.zig`). PNG and JPEG, and whatever else the decoder reads.

const std = @import("std");
const asset = @import("asset");
const zigimg = @import("zigimg");

/// A decoded image, tight rows, top row first: four bytes a texel (`decodeRgba8`) or one (`decodeR8`).
pub const DecodedImage = struct {
    size: asset.TextureImage.Size,
    pixels: []u8,

    pub fn deinit(self: *DecodedImage, allocator: std.mem.Allocator) void {
        allocator.free(self.pixels);
    }
};

/// What decoding an image fails with: the decoder's errors, an image it does not read among them.
pub const DecodeError = zigimg.Image.ReadError;

/// Red, green, blue and alpha, a byte each.
pub fn decodeRgba8(allocator: std.mem.Allocator, bytes: []const u8) DecodeError!DecodedImage {
    return decode(allocator, bytes, 4);
}

/// One channel — the red, which a grayscale image's every channel is.
pub fn decodeR8(allocator: std.mem.Allocator, bytes: []const u8) DecodeError!DecodedImage {
    return decode(allocator, bytes, 1);
}

/// A channel in `[0, 1]` as the nearest of its 256 byte values, clamped: how a decoded channel and a
/// mip level's average are written back to bytes alike.
pub fn quantizeChannel(value: f32) u8 {
    return @intFromFloat(@round(@min(@max(value, 0), 1) * 255));
}

fn decode(allocator: std.mem.Allocator, bytes: []const u8, comptime texel_bytes: u8) DecodeError!DecodedImage {
    var image = try zigimg.Image.fromMemory(allocator, bytes);
    defer image.deinit(allocator);

    const size: asset.TextureImage.Size = .{ .w = @intCast(image.width), .h = @intCast(image.height) };
    const pixel_count = image.width * image.height;
    const pixels = try allocator.alloc(u8, pixel_count * texel_bytes);
    errdefer allocator.free(pixels);

    switch (image.pixels) {
        // Eight bits a channel, as nearly every PNG and every JPEG is: copied, with no float between.
        .rgba32 => |source| copyTexels(pixels, std.mem.sliceAsBytes(source), 4, texel_bytes),
        .rgb24 => |source| copyTexels(pixels, std.mem.sliceAsBytes(source), 3, texel_bytes),
        .grayscale8 => |source| copyTexels(pixels, std.mem.sliceAsBytes(source), 1, texel_bytes),
        else => {
            var color_it = image.iterator();
            var pixel_index: usize = 0;
            while (color_it.next()) |color| : (pixel_index += 1) {
                const out = pixels[pixel_index * texel_bytes ..][0..texel_bytes];
                const channels = [4]f32{ color.r, color.g, color.b, color.a };
                for (out, channels[0..texel_bytes]) |*byte, channel| byte.* = quantizeChannel(channel);
            }
        },
    }

    return .{ .size = size, .pixels = pixels };
}

/// Texels of `source_bytes` bytes — gray, RGB or RGBA — as texels of `texel_bytes`: the gray in every
/// color channel, an opaque alpha where the source has none, the first `texel_bytes` channels kept. What
/// the decoder's float colors give, byte for byte.
fn copyTexels(pixels: []u8, source: []const u8, comptime source_bytes: u8, comptime texel_bytes: u8) void {
    if (source_bytes == texel_bytes) return @memcpy(pixels, source);
    for (0..pixels.len / texel_bytes) |index| {
        const from = source[index * source_bytes ..][0..source_bytes];
        const rgba: [4]u8 = switch (source_bytes) {
            1 => .{ from[0], from[0], from[0], 255 },
            3 => .{ from[0], from[1], from[2], 255 },
            4 => from.*,
            else => comptime unreachable,
        };
        pixels[index * texel_bytes ..][0..texel_bytes].* = rgba[0..texel_bytes].*;
    }
}

test "an eight-bit image's texels are its bytes, gray and RGB filled out and RGBA cut to its red" {
    // One texel of each kind of channel: gray, RGB and RGBA with an alpha between. A copy that drops
    // the alpha, swaps a channel or reads a gray as red alone shows in one of them.
    const rgba = [_]u8{ 10, 20, 30, 128, 250, 5, 6, 0 };
    const rgb = [_]u8{ 10, 20, 30, 250, 5, 6 };
    const gray = [_]u8{ 77, 200 };
    const cases = [_]struct { format: zigimg.PixelFormat, bytes: []const u8, rgba8: [8]u8, r8: [2]u8 }{
        .{ .format = .rgba32, .bytes = &rgba, .rgba8 = rgba, .r8 = .{ 10, 250 } },
        .{ .format = .rgb24, .bytes = &rgb, .rgba8 = .{ 10, 20, 30, 255, 250, 5, 6, 255 }, .r8 = .{ 10, 250 } },
        .{ .format = .grayscale8, .bytes = &gray, .rgba8 = .{ 77, 77, 77, 255, 200, 200, 200, 255 }, .r8 = gray },
    };
    for (cases) |case| {
        var image = try zigimg.Image.fromRawPixels(std.testing.allocator, 2, 1, case.bytes, case.format);
        defer image.deinit(std.testing.allocator);
        var write_buffer: [zigimg.io.DEFAULT_BUFFER_SIZE]u8 = undefined;
        const png = try image.writeToMemory(std.testing.allocator, &write_buffer, .{ .png = .{} });

        var color = try decodeRgba8(std.testing.allocator, png);
        defer color.deinit(std.testing.allocator);
        try std.testing.expectEqualSlices(u8, &case.rgba8, color.pixels);
        var distance = try decodeR8(std.testing.allocator, png);
        defer distance.deinit(std.testing.allocator);
        try std.testing.expectEqualSlices(u8, &case.r8, distance.pixels);
    }
}

test "every byte survives decoding to a channel and back, and what is outside [0, 1] is clamped" {
    for (0..256) |value| {
        const channel = @as(f32, @floatFromInt(value)) / 255;
        try std.testing.expectEqual(@as(u8, @intCast(value)), quantizeChannel(channel));
    }
    // Rounded, not truncated: a sixteen-bit channel just under a step lands on the nearer byte.
    try std.testing.expectEqual(@as(u8, 128), quantizeChannel(127.9 / 255.0));
    try std.testing.expectEqual(@as(u8, 0), quantizeChannel(-0.5));
    try std.testing.expectEqual(@as(u8, 255), quantizeChannel(1.5));
}

test "a progressive JPEG with subsampled color and a part block at its edge decodes to its pixels" {
    // 40 by 24, red, green, blue and white quadrants, progressive and 4:2:0: five blocks across, so the
    // last two-block group's second block is padding. A decoder that reads that block as data refuses
    // the file or returns garbage there.
    var image = try decodeRgba8(std.testing.allocator, @embedFile("progressive_jpeg_fixture"));
    defer image.deinit(std.testing.allocator);
    try std.testing.expectEqual(asset.TextureImage.Size{ .w = 40, .h = 24 }, image.size);
    // Each quadrant's center, six pixels from any edge: JPEG is lossy, so within a few steps.
    const centers = [_]struct { x: usize, y: usize, rgb: [3]u8 }{
        .{ .x = 10, .y = 6, .rgb = .{ 255, 0, 0 } },
        .{ .x = 30, .y = 6, .rgb = .{ 0, 255, 0 } },
        .{ .x = 10, .y = 18, .rgb = .{ 0, 0, 255 } },
        .{ .x = 30, .y = 18, .rgb = .{ 255, 255, 255 } },
    };
    for (centers) |center| {
        const texel = image.pixels[(center.y * image.size.w + center.x) * 4 ..][0..4];
        for (texel[0..3], center.rgb) |got, want| try std.testing.expect(@abs(@as(i16, got) - want) <= 16);
        try std.testing.expectEqual(@as(u8, 255), texel[3]);
    }
}

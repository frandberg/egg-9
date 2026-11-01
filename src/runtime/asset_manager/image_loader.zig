//! Image artifacts decoded to tight rows of bytes, for upload: what the manager's textures, atlas pages
//! and font pages are read through.

const std = @import("std");
const math = @import("math");
const zigimg = @import("zigimg");

/// A decoded image, tight rows, top row first: four bytes a texel (`loadRgba8`) or one (`loadR8`).
pub const DecodedImage = struct {
    size: math.Size2Du,
    pixels: []u8,
    texel_bytes: u8,

    pub fn deinit(self: *DecodedImage, allocator: std.mem.Allocator) void {
        allocator.free(self.pixels);
    }
};

/// What decoding an image fails with: opening its file, and the decoder's errors.
pub const LoadError = std.Io.File.OpenError || zigimg.Image.ReadError;

pub fn loadRgba8(allocator: std.mem.Allocator, io: std.Io, path: []const u8) LoadError!DecodedImage {
    return load(allocator, io, path, 4);
}

/// One channel — the red, which a grayscale image's every channel is: a font's distance-field page.
pub fn loadR8(allocator: std.mem.Allocator, io: std.Io, path: []const u8) LoadError!DecodedImage {
    return load(allocator, io, path, 1);
}

/// A channel in `[0, 1]` as the nearest of its 256 byte values, clamped: how a decoded channel and a
/// mip level's average are written back to bytes alike.
pub fn quantizeChannel(value: f32) u8 {
    return @intFromFloat(@round(@min(@max(value, 0), 1) * 255));
}

fn load(allocator: std.mem.Allocator, io: std.Io, path: []const u8, comptime texel_bytes: u8) !DecodedImage {
    var read_buffer: [zigimg.io.DEFAULT_BUFFER_SIZE]u8 = undefined;
    var image = try zigimg.Image.fromFilePath(allocator, io, path, read_buffer[0..]);
    defer image.deinit(allocator);

    const size = math.Size2Du{
        .width = @intCast(image.width),
        .height = @intCast(image.height),
    };
    const pixel_count = image.width * image.height;
    const pixels = try allocator.alloc(u8, pixel_count * texel_bytes);
    errdefer allocator.free(pixels);

    var color_it = image.iterator();
    var pixel_index: usize = 0;
    while (color_it.next()) |color| : (pixel_index += 1) {
        const out = pixels[pixel_index * texel_bytes ..][0..texel_bytes];
        const channels = [4]f32{ color.r, color.g, color.b, color.a };
        for (out, channels[0..texel_bytes]) |*byte, channel| byte.* = quantizeChannel(channel);
    }

    return .{
        .size = size,
        .pixels = pixels,
        .texel_bytes = texel_bytes,
    };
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

test "a progressive JPEG with subsampled colour and a part block at its edge decodes to its pixels" {
    // 40 by 24, red, green, blue and white quadrants, progressive and 4:2:0: five blocks across, so the
    // last two-block group's second block is padding. A decoder that reads that block as data refuses
    // the file or returns garbage there.
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "progressive.jpg", .data = @embedFile("progressive_jpeg_fixture") });
    const path = try std.fs.path.join(std.testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path, "progressive.jpg" });
    defer std.testing.allocator.free(path);

    var image = try loadRgba8(std.testing.allocator, std.testing.io, path);
    defer image.deinit(std.testing.allocator);
    try std.testing.expectEqual(math.Size2Du{ .width = 40, .height = 24 }, image.size);
    // Each quadrant's centre, six pixels from any edge: JPEG is lossy, so within a few steps.
    const centres = [_]struct { x: usize, y: usize, rgb: [3]u8 }{
        .{ .x = 10, .y = 6, .rgb = .{ 255, 0, 0 } },
        .{ .x = 30, .y = 6, .rgb = .{ 0, 255, 0 } },
        .{ .x = 10, .y = 18, .rgb = .{ 0, 0, 255 } },
        .{ .x = 30, .y = 18, .rgb = .{ 255, 255, 255 } },
    };
    for (centres) |centre| {
        const texel = image.pixels[(centre.y * image.size.width + centre.x) * 4 ..][0..4];
        for (texel[0..3], centre.rgb) |got, want| try std.testing.expect(@abs(@as(i16, got) - want) <= 16);
        try std.testing.expectEqual(@as(u8, 255), texel[3]);
    }
}

//! `utils.png` read back by a decoder of its own: zigimg, which `utils` cannot see, so the round trip
//! is a root of the build's (root `CLAUDE.md`, Testing).

const std = @import("std");
const utils = @import("utils");
const zigimg = @import("zigimg");

/// `width` × `height` RGBA texels written by `utils.png` and read by zigimg, which checks the
/// signature, each chunk's CRC-32 and the zlib stream's Adler-32 on the way — compressed and stored
/// alike.
fn expectRoundTrip(width: u32, height: u32, pixels: []const u8) !void {
    const allocator = std.testing.allocator;
    for ([_]utils.png.Compression{ .fast, .none }) |compression| {
        var out: std.Io.Writer.Allocating = .init(allocator);
        defer out.deinit();
        try utils.png.writeRgba8(allocator, &out.writer, width, height, pixels, compression);

        var image = try zigimg.Image.fromMemory(allocator, out.written());
        defer image.deinit(allocator);
        try std.testing.expectEqual(@as(usize, width), image.width);
        try std.testing.expectEqual(@as(usize, height), image.height);
        try std.testing.expect(image.pixels == .rgba32);
        try std.testing.expectEqualSlices(u8, pixels, std.mem.sliceAsBytes(image.pixels.rgba32));
    }
}

// Thirteen texels a row is 52 bytes and seven rows: neither a power of two nor a multiple of the
// compressor's blocks. Every texel is its own, so a row out of place, a channel swapped or a row's
// filter byte read as a pixel all show; alpha varies too, which a writer dropping it would lose.
test "a PNG written is read back with every pixel as it was" {
    const width = 13;
    const height = 7;
    var pixels: [width * height * 4]u8 = undefined;
    for (0..height) |y| for (0..width) |x| {
        const texel = pixels[(y * width + x) * 4 ..][0..4];
        texel.* = .{ @intCast(x * 19), @intCast(y * 36), @intCast((x * 7 + y * 11) % 256), @intCast(255 - x * y) };
    };
    try expectRoundTrip(width, height, &pixels);
}

// A frame's worth of noise, which the compressor cannot shorten: stored blocks either way, an IDAT
// larger than the compressor's window, and stored three blocks long.
test "a PNG of pixels that do not compress is read back whole" {
    const width = 301;
    const height = 113;
    const pixels = try std.testing.allocator.alloc(u8, width * height * 4);
    defer std.testing.allocator.free(pixels);
    var prng = std.Random.DefaultPrng.init(9);
    prng.random().bytes(pixels);
    try expectRoundTrip(width, height, pixels);
}

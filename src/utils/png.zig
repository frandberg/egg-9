//! Images written as PNG: 8-bit RGBA, unfiltered rows, one compressed `IDAT` — the smallest writer
//! that gives an image any viewer opens. Nothing here reads a PNG.

const std = @import("std");
const flate = std.compress.flate;

/// What `writeRgba8` fails with: memory for the compressed pixels, and the writer's own failure.
pub const WriteError = std.mem.Allocator.Error || std.Io.Writer.Error;

const signature = [_]u8{ 0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n' };

/// Write `pixels`, `width` × `height` RGBA texels of one byte a channel, top row first, as a PNG to
/// `writer`. The channels are written as they are: a PNG without a color-space chunk is read as sRGB,
/// so `pixels` holds sRGB-encoded color. `allocator` holds the compressed pixels until they are
/// written, as one `IDAT` chunk. Neither side may be zero, nor past PNG's 2³¹ − 1.
pub fn writeRgba8(allocator: std.mem.Allocator, writer: *std.Io.Writer, width: u32, height: u32, pixels: []const u8) WriteError!void {
    std.debug.assert(width > 0 and height > 0 and width <= std.math.maxInt(i32) and height <= std.math.maxInt(i32));
    std.debug.assert(pixels.len == @as(usize, width) * height * 4);

    try writer.writeAll(&signature);

    var header: [13]u8 = undefined;
    std.mem.writeInt(u32, header[0..4], width, .big);
    std.mem.writeInt(u32, header[4..8], height, .big);
    // Eight bits a channel, color type 6 (RGBA), deflate, adaptive filtering (each row's filter type is
    // its first byte), no interlace.
    header[8..13].* = .{ 8, 6, 0, 0, 0 };
    try writeChunk(writer, "IHDR", &header);

    // The compressor writes through a buffer of more than eight bytes.
    var compressed: std.Io.Writer.Allocating = try .initCapacity(allocator, 4096);
    defer compressed.deinit();
    compressRows(allocator, &compressed.writer, width, pixels) catch |err| switch (err) {
        // Written into memory: a write that fails is out of memory.
        error.WriteFailed => return error.OutOfMemory,
        error.OutOfMemory => |e| return e,
    };
    try writeChunk(writer, "IDAT", compressed.written());
    try writeChunk(writer, "IEND", "");
}

/// The rows of `pixels` as a zlib stream into `out`, each led by filter type 0: its bytes as they are.
fn compressRows(allocator: std.mem.Allocator, out: *std.Io.Writer, width: u32, pixels: []const u8) (std.mem.Allocator.Error || std.Io.Writer.Error)!void {
    const window = try allocator.alloc(u8, flate.max_window_len);
    defer allocator.free(window);
    // Its match tables are large for a stack: on the heap, and never moved after `init`, since its
    // writer is found from where it sits.
    const compress = try allocator.create(flate.Compress);
    defer allocator.destroy(compress);
    compress.* = try .init(out, window, .zlib, .fastest);
    const row_len = @as(usize, width) * 4;
    var row: usize = 0;
    while (row < pixels.len) : (row += row_len) {
        try compress.writer.writeByte(0);
        try compress.writer.writeAll(pixels[row..][0..row_len]);
    }
    try compress.finish();
}

/// One chunk: its length, its type, its data and the CRC-32 of the type and data.
fn writeChunk(writer: *std.Io.Writer, comptime kind: *const [4]u8, data: []const u8) std.Io.Writer.Error!void {
    try writer.writeInt(u32, @intCast(data.len), .big);
    try writer.writeAll(kind);
    try writer.writeAll(data);
    var crc: std.hash.Crc32 = .init();
    crc.update(kind);
    crc.update(data);
    try writer.writeInt(u32, crc.final(), .big);
}

// The round trip through a decoder is `tests/png/png.zig`: `utils` cannot see the decoder.

test "a PNG is its signature, a header naming its size and kind, its pixels and an end, each chunk checked" {
    const pixels = [_]u8{ 255, 0, 0, 255, 0, 255, 0, 128 };
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try writeRgba8(std.testing.allocator, &out.writer, 2, 1, &pixels);
    const bytes = out.written();

    try std.testing.expectEqualSlices(u8, &signature, bytes[0..8]);
    // IHDR: thirteen bytes, 2 × 1, eight bits of RGBA, and the CRC-32 every decoder checks — the
    // CRC-32 of "IHDR" and its data, as zlib computes it.
    try std.testing.expectEqualSlices(u8, &.{ 0, 0, 0, 13, 'I', 'H', 'D', 'R', 0, 0, 0, 2, 0, 0, 0, 1, 8, 6, 0, 0, 0 }, bytes[8..29]);
    try std.testing.expectEqual(@as(u32, 0xF4227F8A), std.mem.readInt(u32, bytes[29..33], .big));
    try std.testing.expectEqualSlices(u8, "IDAT", bytes[37..41]);
    // IEND is twelve bytes, always the same: no data, and the CRC-32 of "IEND".
    try std.testing.expectEqualSlices(u8, &.{ 0, 0, 0, 0, 'I', 'E', 'N', 'D', 0xAE, 0x42, 0x60, 0x82 }, bytes[bytes.len - 12 ..]);

    // The IDAT's zlib stream holds each row led by its filter type, 0.
    const idat_len = std.mem.readInt(u32, bytes[33..37], .big);
    var stream: std.Io.Reader = .fixed(bytes[41..][0..idat_len]);
    var window: [flate.max_window_len]u8 = undefined;
    var decompress: flate.Decompress = .init(&stream, .zlib, &window);
    var rows: [9]u8 = undefined;
    try decompress.reader.readSliceAll(&rows);
    try std.testing.expectEqualSlices(u8, &[_]u8{0} ++ pixels, &rows);
}

test "a PNG's compressed pixels failing to fit in memory are out of memory, written nowhere" {
    const pixels: [4 * 3 * 2]u8 = @splat(7);
    var index: usize = 0;
    while (true) : (index += 1) {
        var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{ .fail_index = index });
        var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
        defer out.deinit();
        writeRgba8(failing.allocator(), &out.writer, 3, 2, &pixels) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            // Only the signature and the header, written before the pixels are compressed.
            try std.testing.expectEqual(@as(usize, 8 + 25), out.written().len);
            continue;
        };
        try std.testing.expect(!failing.has_induced_failure);
        break;
    }
}

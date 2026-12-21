//! Images written as PNG: 8-bit RGBA, unfiltered rows, one `IDAT`, its pixels compressed or stored as
//! they are (`Compression`) — the smallest writer that gives an image any viewer opens. Nothing here
//! reads a PNG.

const std = @import("std");
const flate = std.compress.flate;

/// How `writeRgba8` stores the pixels. Both are read by every decoder; they differ in time and size.
pub const Compression = enum {
    /// Deflate at its fastest level: a game's frame at a tenth of its size or less, at about
    /// 50 ms for 2560 × 1440 in an optimized build and twenty times that in a debug one.
    fast,
    /// Stored as they are, in deflate's uncompressed blocks: four bytes a pixel and one a row, at
    /// about 50 ms for 2560 × 1440 in a debug build too.
    none,
};

/// What `writeRgba8` fails with: memory for the compressed pixels, and the writer's own failure.
pub const WriteError = std.mem.Allocator.Error || std.Io.Writer.Error;

const signature = [_]u8{ 0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n' };

/// Write `pixels`, `width` × `height` RGBA texels of one byte a channel, top row first, as a PNG to
/// `writer`. The channels are written as they are: a PNG without a color-space chunk is read as sRGB,
/// so `pixels` holds sRGB-encoded color. `compression` says how they are stored. `allocator` holds
/// the encoded pixels until they are written, as one `IDAT` chunk. Neither side may be zero, nor past
/// PNG's 2³¹ − 1.
pub fn writeRgba8(allocator: std.mem.Allocator, writer: *std.Io.Writer, width: u32, height: u32, pixels: []const u8, compression: Compression) WriteError!void {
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
    const encoded = switch (compression) {
        .fast => compressRows(allocator, &compressed.writer, width, pixels),
        .none => storeRows(&compressed, width, pixels),
    };
    encoded catch |err| switch (err) {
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

/// The rows of `pixels` as a zlib stream into `out` of deflate's stored blocks, each row led by filter
/// type 0: the bytes as they are, 65535 to a block, and the Adler-32 of them all.
fn storeRows(out: *std.Io.Writer.Allocating, width: u32, pixels: []const u8) std.mem.Allocator.Error!void {
    const row_len = @as(usize, width) * 4;
    const height = pixels.len / row_len;
    const filtered_len = height * (row_len + 1);
    const block_len = std.math.maxInt(u16);
    const block_count = std.math.divCeil(usize, filtered_len, block_len) catch unreachable;
    // The zlib header, each block's five-byte header, the rows, and the Adler-32.
    try out.ensureTotalCapacityPrecise(out.written().len + 2 + block_count * 5 + filtered_len + 4);
    const w = &out.writer;
    // Deflate with a 32 KiB window, no preset dictionary, the fastest level: its check bits make the
    // header a multiple of 31.
    w.writeAll(&.{ 0x78, 0x01 }) catch unreachable;
    var adler: Adler32 = .{};
    var block_left: usize = 0;
    var written: usize = 0;
    var row: usize = 0;
    while (row < pixels.len) : (row += row_len) {
        var piece: []const u8 = &.{0};
        var rest = pixels[row..][0..row_len];
        while (true) {
            if (piece.len == 0) {
                if (rest.len == 0) break;
                piece = rest;
                rest = &.{};
            }
            if (block_left == 0) {
                block_left = @min(block_len, filtered_len - written);
                const is_final = written + block_left == filtered_len;
                const len: u16 = @intCast(block_left);
                var header: [5]u8 = undefined;
                header[0] = @intFromBool(is_final); // BFINAL, then BTYPE 00: stored.
                std.mem.writeInt(u16, header[1..3], len, .little);
                std.mem.writeInt(u16, header[3..5], ~len, .little);
                w.writeAll(&header) catch unreachable;
            }
            const take = piece[0..@min(piece.len, block_left)];
            w.writeAll(take) catch unreachable;
            adler.update(take);
            block_left -= take.len;
            written += take.len;
            piece = piece[take.len..];
        }
    }
    w.writeInt(u32, adler.final(), .big) catch unreachable;
}

/// One chunk: its length, its type, its data and the CRC-32 of the type and data.
fn writeChunk(writer: *std.Io.Writer, comptime kind: *const [4]u8, data: []const u8) std.Io.Writer.Error!void {
    try writer.writeInt(u32, @intCast(data.len), .big);
    try writer.writeAll(kind);
    try writer.writeAll(data);
    var crc: Crc32 = .{};
    crc.update(kind);
    crc.update(data);
    try writer.writeInt(u32, crc.final(), .big);
}

// The two checksums are this file's own rather than `std.hash`'s: a debug build compiles std unoptimized,
// where its CRC-32 and Adler-32 over a stored frame take four times the rest of the write.

/// The CRC-32 of zlib and PNG (ISO-HDLC), eight bytes a step through eight tables.
const Crc32 = struct {
    state: u32 = 0xffff_ffff,

    const tables = tables: {
        @setEvalBranchQuota(20_000);
        var result: [8][256]u32 = undefined;
        for (&result[0], 0..) |*entry, byte| {
            var crc: u32 = byte;
            for (0..8) |_| crc = if (crc & 1 != 0) (crc >> 1) ^ 0xedb8_8320 else crc >> 1;
            entry.* = crc;
        }
        for (1..8) |table| for (&result[table], 0..) |*entry, byte| {
            const previous = result[table - 1][byte];
            entry.* = (previous >> 8) ^ result[0][@as(u8, @truncate(previous))];
        };
        break :tables result;
    };

    fn update(self: *Crc32, bytes: []const u8) void {
        // Every index is a byte into a table of 256.
        @setRuntimeSafety(false);
        var crc = self.state;
        var i: usize = 0;
        while (i + 8 <= bytes.len) : (i += 8) {
            const low = std.mem.readInt(u32, bytes[i..][0..4], .little) ^ crc;
            const high = std.mem.readInt(u32, bytes[i + 4 ..][0..4], .little);
            crc = tables[7][@as(u8, @truncate(low))] ^ tables[6][@as(u8, @truncate(low >> 8))] ^
                tables[5][@as(u8, @truncate(low >> 16))] ^ tables[4][low >> 24] ^
                tables[3][@as(u8, @truncate(high))] ^ tables[2][@as(u8, @truncate(high >> 8))] ^
                tables[1][@as(u8, @truncate(high >> 16))] ^ tables[0][high >> 24];
        }
        for (bytes[i..]) |byte| crc = (crc >> 8) ^ tables[0][@as(u8, @truncate(crc)) ^ byte];
        self.state = crc;
    }

    fn final(self: Crc32) u32 {
        return ~self.state;
    }
};

/// zlib's Adler-32, thirty-two bytes a step.
const Adler32 = struct {
    low: u32 = 1,
    high: u32 = 0,

    const modulus = 65521;
    const lanes = 32;
    /// Each byte of a step is added into `high` once for every byte after it in the step, and itself.
    const weights: @Vector(lanes, u16) = weights: {
        var result: [lanes]u16 = undefined;
        for (&result, 0..) |*weight, lane| weight.* = lanes - lane;
        break :weights result;
    };
    /// The most bytes a step at a time can add before `high` could pass 2³² − 1 (zlib's 5552, down to a
    /// whole number of steps).
    const run_max = 5552 / lanes * lanes;

    fn update(self: *Adler32, bytes: []const u8) void {
        // Bounded by `run_max`: no sum wraps.
        @setRuntimeSafety(false);
        var low = self.low;
        var high = self.high;
        var i: usize = 0;
        while (i < bytes.len) {
            const end = i + @min(bytes.len - i, run_max);
            while (i + lanes <= end) : (i += lanes) {
                const step: @Vector(lanes, u16) = bytes[i..][0..lanes].*;
                high += low * lanes + @reduce(.Add, @as(@Vector(lanes, u32), step * weights));
                low += @reduce(.Add, @as(@Vector(lanes, u32), step));
            }
            for (bytes[i..end]) |byte| {
                low += byte;
                high += low;
            }
            i = end;
            low %= modulus;
            high %= modulus;
        }
        self.low = low;
        self.high = high;
    }

    fn final(self: Adler32) u32 {
        return self.low | self.high << 16;
    }
};

// The round trip through a decoder is `tests/png/png.zig`: `utils` cannot see the decoder.

test "a PNG is its signature, a header naming its size and kind, its pixels and an end, each chunk checked" {
    const pixels = [_]u8{ 255, 0, 0, 255, 0, 255, 0, 128 };
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try writeRgba8(std.testing.allocator, &out.writer, 2, 1, &pixels, .fast);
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
    for ([_]Compression{ .fast, .none }) |compression| {
        var index: usize = 0;
        while (true) : (index += 1) {
            var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{ .fail_index = index });
            var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
            defer out.deinit();
            writeRgba8(failing.allocator(), &out.writer, 3, 2, &pixels, compression) catch |err| {
                try std.testing.expectEqual(error.OutOfMemory, err);
                // Only the signature and the header, written before the pixels are encoded.
                try std.testing.expectEqual(@as(usize, 8 + 25), out.written().len);
                continue;
            };
            try std.testing.expect(!failing.has_induced_failure);
            break;
        }
    }
}

// std's checksums are the reference: a table built wrong, a step's weights off by one or a sum reduced
// too late changes the result. Lengths that are no multiple of a step, and one past `run_max`, take every
// path; fed in pieces, the state carries across.
test "the CRC-32 and Adler-32 are std's, whole and in pieces" {
    var bytes: [3 * Adler32.run_max + 77]u8 = undefined;
    var prng = std.Random.DefaultPrng.init(5);
    prng.random().bytes(&bytes);
    // All 255 is the largest each sum can grow by.
    @memset(bytes[0 .. Adler32.run_max + 40], 255);
    for ([_]usize{ 0, 1, 7, 8, 31, 33, Adler32.run_max + 1, bytes.len }) |len| {
        var crc: Crc32 = .{};
        crc.update(bytes[0..len]);
        try std.testing.expectEqual(std.hash.Crc32.hash(bytes[0..len]), crc.final());
        var adler: Adler32 = .{};
        adler.update(bytes[0..len]);
        try std.testing.expectEqual(std.hash.Adler32.hash(bytes[0..len]), adler.final());
    }
    var crc: Crc32 = .{};
    var adler: Adler32 = .{};
    for ([_][2]usize{ .{ 0, 13 }, .{ 13, 4000 }, .{ 4000, bytes.len } }) |range| {
        crc.update(bytes[range[0]..range[1]]);
        adler.update(bytes[range[0]..range[1]]);
    }
    try std.testing.expectEqual(std.hash.Crc32.hash(&bytes), crc.final());
    try std.testing.expectEqual(std.hash.Adler32.hash(&bytes), adler.final());
}

// 300 × 60 texels are 72 060 filtered bytes: two stored blocks, the first full and its last row split
// across the two. The stream must be read back to the rows, and be exactly that size: the rows, each
// block's header, zlib's and its check — nothing compressed.
test "a PNG stored uncompressed holds its rows in stored blocks, read back as they were" {
    const width = 300;
    const height = 60;
    const pixels = try std.testing.allocator.alloc(u8, width * height * 4);
    defer std.testing.allocator.free(pixels);
    var prng = std.Random.DefaultPrng.init(11);
    prng.random().bytes(pixels);
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try writeRgba8(std.testing.allocator, &out.writer, width, height, pixels, .none);
    const bytes = out.written();

    const filtered_len = height * (width * 4 + 1);
    const idat_len = std.mem.readInt(u32, bytes[33..37], .big);
    try std.testing.expectEqual(@as(u32, 2 + 2 * 5 + filtered_len + 4), idat_len);
    // The first block not final, full; the second final, the rest.
    const idat = bytes[41..][0..idat_len];
    try std.testing.expectEqualSlices(u8, &.{ 0x78, 0x01, 0, 0xff, 0xff, 0, 0 }, idat[0..7]);
    const second = idat[2 + 5 + 65535 ..][0..5];
    try std.testing.expectEqual(@as(u8, 1), second[0]);
    try std.testing.expectEqual(@as(u16, filtered_len - 65535), std.mem.readInt(u16, second[1..3], .little));

    var stream: std.Io.Reader = .fixed(idat);
    var window: [flate.max_window_len]u8 = undefined;
    var decompress: flate.Decompress = .init(&stream, .zlib, &window);
    const rows = try decompress.reader.allocRemaining(std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(rows);
    try std.testing.expectEqual(filtered_len, rows.len);
    for (0..height) |y| {
        const row = rows[y * (width * 4 + 1) ..][0 .. width * 4 + 1];
        try std.testing.expectEqual(@as(u8, 0), row[0]);
        try std.testing.expectEqualSlices(u8, pixels[y * width * 4 ..][0 .. width * 4], row[1..]);
    }
}

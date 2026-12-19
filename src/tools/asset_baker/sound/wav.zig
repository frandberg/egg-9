//! A WAV file read in pure Zig: RIFF's chunks walked for its `fmt ` and its `data`, and its samples
//! converted to 16 bits. PCM of 8, 16, 24 or 32 bits and 32-bit float, plain or in
//! `WAVE_FORMAT_EXTENSIBLE`'s wrapping; anything else refused by name.

const std = @import("std");

/// How a WAV's samples are stored.
pub const Encoding = enum {
    /// Unsigned 8-bit, 128 the silence.
    pcm_u8,
    /// Signed little-endian integers of 16, 24 and 32 bits.
    pcm_s16,
    pcm_s24,
    pcm_s32,
    /// Little-endian `f32`, full scale at ±1.
    float32,

    pub fn bytesPerSample(self: Encoding) u32 {
        return switch (self) {
            .pcm_u8 => 1,
            .pcm_s16 => 2,
            .pcm_s24 => 3,
            .pcm_s32, .float32 => 4,
        };
    }
};

/// The sound a WAV holds: how it is stored, and its frames as the file has them.
pub const Sound = struct {
    encoding: Encoding,
    /// At least one. How many a sound may have is the bake's to judge.
    channels: u16,
    /// Frames per second, as the file says: any value, which the bake judges.
    rate: u32,
    frame_count: u32,
    /// The `data` chunk's frames, a slice of the file: `frame_count * channels` samples, each
    /// `encoding.bytesPerSample()` bytes.
    data: []const u8,

    /// Every sample, frame after frame, at 16 bits, into `out`, which holds exactly
    /// `frame_count * channels` of them. A wider integer keeps its top 16 bits; 8 bits are shifted up
    /// to them; a float is clamped to ±1 and scaled by 32767, rounded, and not a number is silence.
    pub fn decode(self: Sound, out: []i16) void {
        std.debug.assert(out.len == @as(usize, self.frame_count) * self.channels);
        const width = self.encoding.bytesPerSample();
        for (out, 0..) |*sample, index| {
            const bytes = self.data[index * width ..][0..width];
            sample.* = switch (self.encoding) {
                .pcm_u8 => (@as(i16, bytes[0]) - 128) << 8,
                .pcm_s16 => std.mem.readInt(i16, bytes[0..2], .little),
                .pcm_s24 => @intCast(std.mem.readInt(i24, bytes[0..3], .little) >> 8),
                .pcm_s32 => @intCast(std.mem.readInt(i32, bytes[0..4], .little) >> 16),
                .float32 => convertFloat(@bitCast(std.mem.readInt(u32, bytes[0..4], .little))),
            };
        }
    }
};

fn convertFloat(value: f32) i16 {
    if (std.math.isNan(value)) return 0;
    return @intFromFloat(@round(std.math.clamp(value, -1, 1) * 32767));
}

/// What `read` refuses.
pub const ReadError = error{
    /// Not a RIFF file of WAVE form.
    WavUnrecognized,
    /// A chunk whose size reaches past the end of the file.
    WavChunkOutOfBounds,
    /// No `fmt ` chunk.
    WavFormatMissing,
    /// No `data` chunk.
    WavDataMissing,
    /// A `fmt ` chunk too short for its fields, of no channel, or whose block is not its channels'
    /// samples.
    WavFormatInvalid,
    /// A format tag, sub-format or sample width other than PCM of 8, 16, 24 or 32 bits or 32-bit float.
    WavEncodingUnsupported,
    /// A `data` chunk that is not a whole number of frames.
    WavLengthMismatch,
};

/// The format tags read: PCM, IEEE float, and the extensible wrapping whose sub-format is one of them.
const tag_pcm = 1;
const tag_float = 3;
const tag_extensible = 0xfffe;
/// What follows the tag in an extensible sub-format's GUID for every format of a classic tag.
const guid_tail = [14]u8{ 0x00, 0x00, 0x00, 0x00, 0x10, 0x00, 0x80, 0x00, 0x00, 0xaa, 0x00, 0x38, 0x9b, 0x71 };

/// The sound `bytes` holds, its data a slice of them: nothing is copied or allocated, so `bytes` must
/// outlive it. Chunks are walked within what the RIFF header says it holds, so bytes appended after it
/// are not read; the first `fmt ` and the first `data` count, any other chunk is passed over.
pub fn read(bytes: []const u8) ReadError!Sound {
    if (bytes.len < 12 or !std.mem.eql(u8, bytes[0..4], "RIFF") or !std.mem.eql(u8, bytes[8..12], "WAVE")) return error.WavUnrecognized;
    const riff_end = @min(bytes.len, 8 + @as(usize, std.mem.readInt(u32, bytes[4..8], .little)));
    var rest = bytes[12..@max(12, riff_end)];
    var format_chunk: ?[]const u8 = null;
    var data_chunk: ?[]const u8 = null;
    while (rest.len >= 8) {
        const size = std.mem.readInt(u32, rest[4..8], .little);
        if (size > rest.len - 8) return error.WavChunkOutOfBounds;
        const body = rest[8..][0..size];
        if (std.mem.eql(u8, rest[0..4], "fmt ")) {
            if (format_chunk == null) format_chunk = body;
        } else if (std.mem.eql(u8, rest[0..4], "data")) {
            if (data_chunk == null) data_chunk = body;
        }
        // A chunk of odd size is followed by a pad byte, which the last chunk may leave out.
        rest = rest[@min(rest.len, 8 + @as(usize, size) + (size & 1))..];
    }
    const fmt = format_chunk orelse return error.WavFormatMissing;
    const data = data_chunk orelse return error.WavDataMissing;

    if (fmt.len < 16) return error.WavFormatInvalid;
    var tag = std.mem.readInt(u16, fmt[0..2], .little);
    const channels = std.mem.readInt(u16, fmt[2..4], .little);
    const rate = std.mem.readInt(u32, fmt[4..8], .little);
    const block_align = std.mem.readInt(u16, fmt[12..14], .little);
    const bits = std.mem.readInt(u16, fmt[14..16], .little);
    if (tag == tag_extensible) {
        // The extension's size, then the bits that count, the speakers' mask and the sub-format, whose
        // first two bytes are a classic tag.
        if (fmt.len < 40 or std.mem.readInt(u16, fmt[16..18], .little) < 22) return error.WavFormatInvalid;
        if (std.mem.readInt(u16, fmt[18..20], .little) > bits) return error.WavFormatInvalid;
        if (!std.mem.eql(u8, fmt[26..40], &guid_tail)) return error.WavEncodingUnsupported;
        tag = std.mem.readInt(u16, fmt[24..26], .little);
    }
    const encoding: Encoding = switch (tag) {
        tag_pcm => switch (bits) {
            8 => .pcm_u8,
            16 => .pcm_s16,
            24 => .pcm_s24,
            32 => .pcm_s32,
            else => return error.WavEncodingUnsupported,
        },
        tag_float => if (bits == 32) .float32 else return error.WavEncodingUnsupported,
        else => return error.WavEncodingUnsupported,
    };
    if (channels == 0 or block_align != @as(u32, channels) * encoding.bytesPerSample()) return error.WavFormatInvalid;
    if (data.len % block_align != 0) return error.WavLengthMismatch;
    return .{
        .encoding = encoding,
        .channels = channels,
        .rate = rate,
        .frame_count = @intCast(data.len / block_align),
        .data = data,
    };
}

/// What a test writes into a WAV it makes.
const TestFormat = struct {
    tag: u16 = tag_pcm,
    channels: u16 = 2,
    rate: u32 = 22_050,
    bits: u16 = 16,
    /// The block, if not the channels' samples.
    block_align: ?u16 = null,
    /// Written in the extensible wrapping, this tag its sub-format's.
    extensible: bool = false,
};

/// A WAV of `format` holding `data`, a `LIST` chunk of odd size and its pad byte between the two — a
/// chunk a reader passes over — written into `buffer`.
fn writeTestWav(buffer: []u8, format: TestFormat, data: []const u8) []const u8 {
    var writer: std.Io.Writer = .fixed(buffer);
    const fmt_size: u32 = if (format.extensible) 40 else 16;
    const list = "INFOx";
    const riff_size: u32 = @intCast(4 + (8 + fmt_size) + (8 + list.len + 1) + (8 + data.len));
    const block_align = format.block_align orelse format.channels * (format.bits / 8);
    writer.writeAll("RIFF") catch unreachable;
    writer.writeInt(u32, riff_size, .little) catch unreachable;
    writer.writeAll("WAVEfmt ") catch unreachable;
    writer.writeInt(u32, fmt_size, .little) catch unreachable;
    writer.writeInt(u16, if (format.extensible) tag_extensible else format.tag, .little) catch unreachable;
    writer.writeInt(u16, format.channels, .little) catch unreachable;
    writer.writeInt(u32, format.rate, .little) catch unreachable;
    writer.writeInt(u32, format.rate * block_align, .little) catch unreachable;
    writer.writeInt(u16, block_align, .little) catch unreachable;
    writer.writeInt(u16, format.bits, .little) catch unreachable;
    if (format.extensible) {
        writer.writeInt(u16, 22, .little) catch unreachable;
        writer.writeInt(u16, format.bits, .little) catch unreachable;
        writer.writeInt(u32, 3, .little) catch unreachable;
        writer.writeInt(u16, format.tag, .little) catch unreachable;
        writer.writeAll(&guid_tail) catch unreachable;
    }
    writer.writeAll("LIST") catch unreachable;
    writer.writeInt(u32, list.len, .little) catch unreachable;
    writer.writeAll(list ++ "\x00") catch unreachable;
    writer.writeAll("data") catch unreachable;
    writer.writeInt(u32, @intCast(data.len), .little) catch unreachable;
    writer.writeAll(data) catch unreachable;
    return writer.buffered();
}

fn expectDecoded(format: TestFormat, data: []const u8, expected: []const i16) !void {
    var buffer: [256]u8 = undefined;
    const sound = try read(writeTestWav(&buffer, format, data));
    try std.testing.expectEqual(format.channels, sound.channels);
    try std.testing.expectEqual(format.rate, sound.rate);
    try std.testing.expectEqual(expected.len / format.channels, sound.frame_count);
    var out: [16]i16 = undefined;
    sound.decode(out[0..expected.len]);
    try std.testing.expectEqualSlices(i16, expected, out[0..expected.len]);
}

test "each encoding is read to 16 bits: an integer's top bits, 8 bits shifted up, a float scaled and clamped" {
    // 16 bits as they are, two stereo frames, left first.
    try expectDecoded(.{}, &.{ 0x01, 0x00, 0xff, 0xff, 0x00, 0x80, 0xff, 0x7f }, &.{ 1, -1, -32768, 32767 });
    // 8 bits unsigned: 128 is silence, 0 the most negative, 255 one step short of the top.
    try expectDecoded(.{ .channels = 1, .bits = 8 }, &.{ 128, 0, 255, 129 }, &.{ 0, -32768, 32512, 256 });
    // 24 bits: 0x123456 keeps 0x1234; -1 (0xffffff) floors to -1; the extremes to the 16-bit extremes.
    try expectDecoded(.{ .channels = 1, .bits = 24 }, &.{ 0x56, 0x34, 0x12, 0xff, 0xff, 0xff, 0x00, 0x00, 0x80, 0xff, 0xff, 0x7f }, &.{ 0x1234, -1, -32768, 32767 });
    // 32 bits: 0x12345678 keeps 0x1234.
    try expectDecoded(.{ .channels = 1, .bits = 32 }, &.{ 0x78, 0x56, 0x34, 0x12, 0x00, 0x00, 0x00, 0x80 }, &.{ 0x1234, -32768 });
    // Floats: half scale is 16383.5, rounded away from zero; past ±1 clamped; not a number silent.
    var floats: [5 * 4]u8 = undefined;
    for ([_]f32{ 0.5, -0.5, 2.0, -std.math.inf(f32), std.math.nan(f32) }, 0..) |value, index| {
        std.mem.writeInt(u32, floats[index * 4 ..][0..4], @bitCast(value), .little);
    }
    try expectDecoded(.{ .channels = 1, .tag = tag_float, .bits = 32 }, &floats, &.{ 16384, -16384, 32767, -32767, 0 });
}

test "the extensible wrapping is read as the format its sub-format names" {
    try expectDecoded(.{ .channels = 1, .bits = 24, .extensible = true }, &.{ 0x56, 0x34, 0x12 }, &.{0x1234});
    var half: [4]u8 = undefined;
    std.mem.writeInt(u32, &half, @bitCast(@as(f32, 0.5)), .little);
    try expectDecoded(.{ .channels = 1, .tag = tag_float, .bits = 32, .extensible = true }, &half, &.{16384});
}

test "a chunk past the end, a missing chunk and each format it cannot read are refused by name" {
    var buffer: [256]u8 = undefined;
    const frames = [_]u8{ 1, 0, 2, 0, 3, 0, 4, 0 };
    const good = writeTestWav(&buffer, .{}, &frames);
    _ = try read(good);

    try std.testing.expectError(error.WavUnrecognized, read("RIFF\x04\x00\x00\x00AVI "));
    try std.testing.expectError(error.WavUnrecognized, read("RIFF"));
    // The data chunk claiming a byte more than the file holds.
    var long: [256]u8 = undefined;
    @memcpy(long[0..good.len], good);
    std.mem.writeInt(u32, long[good.len - frames.len - 4 ..][0..4], frames.len + 1, .little);
    try std.testing.expectError(error.WavChunkOutOfBounds, read(long[0..good.len]));
    // Cut before the data chunk, and with its header renamed: no data. The fmt chunk renamed: no fmt.
    try std.testing.expectError(error.WavDataMissing, read(good[0 .. good.len - frames.len - 8]));
    @memcpy(long[0..good.len], good);
    long[good.len - frames.len - 8] = 'D';
    try std.testing.expectError(error.WavDataMissing, read(long[0..good.len]));
    @memcpy(long[0..good.len], good);
    long[12] = 'F';
    try std.testing.expectError(error.WavFormatMissing, read(long[0..good.len]));

    for ([_]TestFormat{ .{ .channels = 0, .block_align = 4 }, .{ .block_align = 2 } }) |format| {
        try std.testing.expectError(error.WavFormatInvalid, read(writeTestWav(&buffer, format, &frames)));
    }
    // A fmt chunk shorter than its fields: PCM, stereo, 22050 Hz, its byte rate and block, no width.
    try std.testing.expectError(error.WavFormatInvalid, read("RIFF\x2a\x00\x00\x00WAVEfmt \x0e\x00\x00\x00" ++
        "\x01\x00\x02\x00\x22\x56\x00\x00\x88\x58\x01\x00\x04\x00" ++ "data\x00\x00\x00\x00"));
    for ([_]TestFormat{
        .{ .tag = 2 }, // ADPCM
        .{ .bits = 12, .block_align = 4 },
        .{ .tag = tag_float, .bits = 64 },
        .{ .tag = 2, .extensible = true },
    }) |format| {
        try std.testing.expectError(error.WavEncodingUnsupported, read(writeTestWav(&buffer, format, &frames)));
    }
    // A sub-format whose first bytes say PCM but whose GUID is of another family — an ambisonic
    // B-format's, say — is not PCM.
    const extensible = writeTestWav(&buffer, .{ .extensible = true }, &frames);
    _ = try read(extensible);
    @memcpy(long[0..extensible.len], extensible);
    long[20 + 26 + 4] ^= 0x01;
    try std.testing.expectError(error.WavEncodingUnsupported, read(long[0..extensible.len]));
    // Three bytes of two-byte stereo frames: a frame and a half.
    try std.testing.expectError(error.WavLengthMismatch, read(writeTestWav(&buffer, .{}, frames[0..6])));
}

test "a chunk's pad byte is passed over, and what follows the RIFF's own size is not read" {
    var buffer: [256]u8 = undefined;
    const frames = [_]u8{ 1, 0, 2, 0 };
    const good = writeTestWav(&buffer, .{}, &frames);
    // The data after the odd-sized LIST chunk is found only past its pad byte.
    try std.testing.expectEqualSlices(u8, &frames, (try read(good)).data);
    // A second data chunk after the RIFF's end, as a tag appended to a file is: not read.
    var appended: [256]u8 = undefined;
    @memcpy(appended[0..good.len], good);
    @memcpy(appended[good.len..][0..10], "data\xff\xff\xff\xff\x00\x00");
    try std.testing.expectEqualSlices(u8, &frames, (try read(appended[0 .. good.len + 10])).data);
    // A second data chunk inside it, the RIFF's size counting it: the first is read.
    @memcpy(appended[good.len..][0..12], "data\x04\x00\x00\x00\x09\x00\x09\x00");
    std.mem.writeInt(u32, appended[4..8], @intCast(good.len + 12 - 8), .little);
    try std.testing.expectEqualSlices(u8, &frames, (try read(appended[0 .. good.len + 12])).data);
}

test "any WAV is refused by name or read to frames inside its data chunk, every sample decoded" {
    // An index past the file, an overflow or a sample read past the data fails here: the file is the
    // user's. The input is a hand-made extensible WAV, a chunk passed over before its data, edited; the
    // corpus's empty input is that WAV unedited.
    try std.testing.fuzz({}, readEditedWav, .{ .corpus = &.{""} });
}

fn readEditedWav(_: void, smith: *std.testing.Smith) anyerror!void {
    var frames: [24]u8 = undefined;
    for (&frames, 0..) |*byte, index| byte.* = @intCast(index * 37 % 256);
    var buffer: [256]u8 = undefined;
    const wav = writeTestWav(&buffer, .{ .bits = 24, .extensible = true }, &frames);
    for (0..smith.valueRangeAtMost(u8, 0, 8)) |_| {
        const at = smith.index(wav.len);
        const len = @min(smith.valueRangeAtMost(u8, 1, 4), wav.len - at);
        smith.bytes(buffer[at..][0..len]);
    }
    const bytes = wav[0 .. wav.len - smith.valueRangeAtMost(u32, 0, @intCast(wav.len))];

    const sound = read(bytes) catch |err| switch (err) {
        error.WavUnrecognized,
        error.WavChunkOutOfBounds,
        error.WavFormatMissing,
        error.WavDataMissing,
        error.WavFormatInvalid,
        error.WavEncodingUnsupported,
        error.WavLengthMismatch,
        => return,
    };
    // Its frames are the data's bytes exactly, and the data is inside the file.
    const start = @intFromPtr(sound.data.ptr) - @intFromPtr(bytes.ptr);
    try std.testing.expect(start <= bytes.len and sound.data.len <= bytes.len - start);
    try std.testing.expect(sound.channels >= 1);
    try std.testing.expectEqual(@as(usize, sound.frame_count) * sound.channels * sound.encoding.bytesPerSample(), sound.data.len);
    const out = try std.testing.allocator.alloc(i16, @as(usize, sound.frame_count) * sound.channels);
    defer std.testing.allocator.free(out);
    sound.decode(out);
}

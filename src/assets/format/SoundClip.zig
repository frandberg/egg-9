//! A sound baked for the mixer: its frames of 16-bit samples at the rate it was recorded at, laid out as
//! a sound is made from them (`core.Audio.createSound`). What `asset_baker` makes of every sound the
//! runtime loads — a WAV or an Ogg Vorbis file decoded at build time — and the loader reads with
//! nothing to decode: the one definition both go through, as `TextureImage.zig` is for textures.
//!
//! **The file** (`egg9.sound`): a header of `header_size` bytes — `magic`, then six little-endian
//! `u32`s: the version, the `Format`, the channels, the rate in frames per second, the number of frames,
//! and a zero — then the frames, each its channels' samples in order (left first), each sample a
//! little-endian `i16`. The file ends where the last frame does.

const std = @import("std");

pub const format_name = "egg9.sound";
pub const format_version = 1;

/// The file's first bytes, which say it is one.
pub const magic = "egg9snd\n".*;
pub const header_size = magic.len + 6 * @sizeOf(u32);
/// What a baked sound's file name ends in, after its source's stem.
pub const file_extension = ".sound";
/// The most channels a sound may have: one (mono) or two (stereo). The mixer's own bound.
pub const max_channels = 2;
/// The rates a sound may have, in frames per second: the mixer's own bounds (`core.Audio.Sound`'s
/// `min_rate` and `max_rate`), restated because `format/` is pure `std`.
pub const min_rate = 8_000;
pub const max_rate = 192_000;

const SoundClip = @This();

/// What each sample is.
pub const Format = enum(u32) {
    /// A signed 16-bit integer, little-endian: -32768 to 32767, full scale either way.
    pcm_s16 = 1,

    pub fn bytesPerSample(self: Format) u32 {
        return switch (self) {
            .pcm_s16 => 2,
        };
    }
};

format: Format,
/// 1 to `max_channels`.
channels: u8,
/// Frames per second, `min_rate` to `max_rate`.
rate: u32,
/// At least one.
frame_count: u32,
/// Every frame's samples, in order, as the file holds them: little-endian, so read them through
/// `readSamples` rather than as `i16`s in place.
samples: []const u8,

/// What `parse` refuses.
pub const ParseError = error{
    /// The file does not start with `magic`, or is shorter than a header.
    SoundClipUnrecognized,
    SoundClipVersionUnsupported,
    SoundClipFormatUnknown,
    /// No channel, or more than `max_channels`.
    SoundClipChannelsUnsupported,
    /// A rate below `min_rate` or above `max_rate`.
    SoundClipRateOutOfRange,
    /// No frame: nothing a voice could play.
    SoundClipEmpty,
    /// The samples are not exactly as many bytes as the frames make.
    SoundClipLengthMismatch,
};

/// The sound `bytes` holds, its samples a slice of them: nothing is copied or allocated, so `bytes`
/// must outlive it. Every field is checked, and the length against them, so whatever it accepts the
/// mixer accepts too.
pub fn parse(bytes: []const u8) ParseError!SoundClip {
    if (bytes.len < header_size or !std.mem.eql(u8, bytes[0..magic.len], &magic)) return error.SoundClipUnrecognized;
    var fields: [6]u32 = undefined;
    for (&fields, 0..) |*field, index| field.* = std.mem.readInt(u32, bytes[magic.len + index * 4 ..][0..4], .little);
    if (fields[0] != format_version) return error.SoundClipVersionUnsupported;
    const format = std.enums.fromInt(Format, fields[1]) orelse return error.SoundClipFormatUnknown;
    if (fields[2] == 0 or fields[2] > max_channels) return error.SoundClipChannelsUnsupported;
    if (fields[3] < min_rate or fields[3] > max_rate) return error.SoundClipRateOutOfRange;
    if (fields[4] == 0) return error.SoundClipEmpty;
    const samples = bytes[header_size..];
    if (samples.len != countBytes(format, @intCast(fields[2]), fields[4])) return error.SoundClipLengthMismatch;
    return .{ .format = format, .channels = @intCast(fields[2]), .rate = fields[3], .frame_count = fields[4], .samples = samples };
}

/// The file: the header, then `samples`, which must be as many bytes as the frames make. Any sound
/// `parse` would accept is written as one it reads back the same.
pub fn write(self: SoundClip, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    std.debug.assert(self.samples.len == countBytes(self.format, self.channels, self.frame_count));
    try writer.writeAll(&magic);
    for ([_]u32{ format_version, @backingInt(self.format), self.channels, self.rate, self.frame_count, 0 }) |field| {
        try writer.writeInt(u32, field, .little);
    }
    try writer.writeAll(self.samples);
}

/// Every sample, frame after frame, into `out`, which holds exactly `frame_count * channels` of them.
pub fn readSamples(self: SoundClip, out: []i16) void {
    std.debug.assert(self.format == .pcm_s16);
    std.debug.assert(out.len == @as(usize, self.frame_count) * self.channels);
    for (out, 0..) |*sample, index| sample.* = std.mem.readInt(i16, self.samples[2 * index ..][0..2], .little);
}

/// The bytes `frame_count` frames of `channels` samples of `format` take.
pub fn countBytes(format: Format, channels: u8, frame_count: u32) usize {
    return @as(usize, frame_count) * channels * format.bytesPerSample();
}

/// Three stereo frames: left 1, 2, 3 and right -1, -2, -32768, as the file holds them.
const test_samples = [_]u8{ 1, 0, 0xff, 0xff, 2, 0, 0xfe, 0xff, 3, 0, 0x00, 0x80 };

fn writeTest(allocator: std.mem.Allocator, clip: SoundClip) ![]u8 {
    var written: std.Io.Writer.Allocating = .init(allocator);
    try clip.write(&written.writer);
    return written.toOwnedSlice();
}

test "a sound is written and read back the same, its samples frame by frame, left first" {
    const clip: SoundClip = .{ .format = .pcm_s16, .channels = 2, .rate = 44_100, .frame_count = 3, .samples = &test_samples };
    const bytes = try writeTest(std.testing.allocator, clip);
    defer std.testing.allocator.free(bytes);
    try std.testing.expectEqual(header_size + test_samples.len, bytes.len);
    // The header, field by field: a field written out of order or big-endian moves one of these.
    try std.testing.expectEqualSlices(u8, "egg9snd\n" ++ "\x01\x00\x00\x00" ++ "\x01\x00\x00\x00" ++ "\x02\x00\x00\x00" ++ "\x44\xac\x00\x00" ++ "\x03\x00\x00\x00" ++ "\x00\x00\x00\x00", bytes[0..header_size]);

    const read = try parse(bytes);
    try std.testing.expectEqual(Format.pcm_s16, read.format);
    try std.testing.expectEqual(@as(u8, 2), read.channels);
    try std.testing.expectEqual(@as(u32, 44_100), read.rate);
    try std.testing.expectEqual(@as(u32, 3), read.frame_count);
    try std.testing.expectEqualSlices(u8, &test_samples, read.samples);
    var samples: [6]i16 = undefined;
    read.readSamples(&samples);
    try std.testing.expectEqualSlices(i16, &.{ 1, -1, 2, -2, 3, -32768 }, &samples);
}

/// A header with any fields, then `samples`, in `buffer`: a file `write` would refuse to make.
fn writeFields(buffer: []u8, fields: [6]u32, samples: []const u8) ![]const u8 {
    var writer: std.Io.Writer = .fixed(buffer);
    try writer.writeAll(&magic);
    for (fields) |field| try writer.writeInt(u32, field, .little);
    try writer.writeAll(samples);
    return writer.buffered();
}

test "each field a file can get wrong is refused by name" {
    var buffer: [header_size + 64]u8 = undefined;
    const good = [6]u32{ format_version, @backingInt(Format.pcm_s16), 2, 44_100, 3, 0 };
    _ = try parse(try writeFields(&buffer, good, &test_samples));

    try std.testing.expectError(error.SoundClipUnrecognized, parse(""));
    try std.testing.expectError(error.SoundClipUnrecognized, parse("RIFF\x00\x00\x00\x00WAVE" ++ @as([20]u8, @splat(0))));
    // A header cut short is no sound either, whatever its first bytes say.
    try std.testing.expectError(error.SoundClipUnrecognized, parse((try writeFields(&buffer, good, &.{}))[0 .. header_size - 1]));

    var version = good;
    version[0] = format_version + 1;
    try std.testing.expectError(error.SoundClipVersionUnsupported, parse(try writeFields(&buffer, version, &test_samples)));
    for ([_]u32{ 0, 2 }) |unknown| {
        var format = good;
        format[1] = unknown;
        try std.testing.expectError(error.SoundClipFormatUnknown, parse(try writeFields(&buffer, format, &test_samples)));
    }
    // Three channels of two frames are as many bytes as two channels of three: the count is refused
    // for itself, not for the length it makes.
    for ([_][2]u32{ .{ 0, 3 }, .{ 3, 2 } }) |shape| {
        var channels = good;
        channels[2] = shape[0];
        channels[4] = shape[1];
        try std.testing.expectError(error.SoundClipChannelsUnsupported, parse(try writeFields(&buffer, channels, &test_samples)));
    }
    // The bounds themselves are rates a sound may have; one past either is not.
    for ([_]u32{ min_rate, max_rate }) |bound| {
        var rate = good;
        rate[3] = bound;
        _ = try parse(try writeFields(&buffer, rate, &test_samples));
    }
    for ([_]u32{ 0, min_rate - 1, max_rate + 1 }) |out_of_range| {
        var rate = good;
        rate[3] = out_of_range;
        try std.testing.expectError(error.SoundClipRateOutOfRange, parse(try writeFields(&buffer, rate, &test_samples)));
    }
    var empty = good;
    empty[4] = 0;
    try std.testing.expectError(error.SoundClipEmpty, parse(try writeFields(&buffer, empty, &.{})));
    // A byte short, a byte over: the frames' bytes exactly, never "at least".
    try std.testing.expectError(error.SoundClipLengthMismatch, parse(try writeFields(&buffer, good, test_samples[0 .. test_samples.len - 1])));
    try std.testing.expectError(error.SoundClipLengthMismatch, parse(try writeFields(&buffer, good, &(test_samples ++ [_]u8{0}))));
    // Mono reads the same bytes as six frames, not three.
    var mono = good;
    mono[2] = 1;
    try std.testing.expectError(error.SoundClipLengthMismatch, parse(try writeFields(&buffer, mono, &test_samples)));
    mono[4] = 6;
    _ = try parse(try writeFields(&buffer, mono, &test_samples));
}

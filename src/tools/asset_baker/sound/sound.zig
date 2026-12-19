//! A sound baked from its source — a WAV (`wav.zig`) or an Ogg Vorbis file (`Vorbis.zig`), told apart
//! by their first bytes — into an `asset.SoundClip`: its frames at 16 bits, at the source's own rate.

const std = @import("std");
const asset = @import("asset");

const wav = @import("wav.zig");
const Vorbis = @import("Vorbis.zig");

const SoundClip = asset.SoundClip;

/// A bound on reading a source: an hour of 48 kHz stereo at 32 bits a sample is some 1.4 GB, and
/// stb_vorbis addresses no more than 2 GiB.
pub const max_source_bytes = 2 << 30;

/// What `bake` fails with: a source of neither format, each format's own refusals, a sound the mixer
/// could not play, and out of memory.
pub const BakeError = wav.ReadError || Vorbis.OpenError || Vorbis.DecodeError || error{
    /// Neither a RIFF WAVE file nor an Ogg stream.
    SoundSourceUnrecognized,
    /// More than two channels, or none: the mixer plays mono and stereo.
    SoundChannelsUnsupported,
    /// A rate outside the mixer's, `SoundClip.min_rate` to `max_rate`.
    SoundRateOutOfRange,
    /// No frame.
    SoundEmpty,
};

/// `source` as a clip, its samples little-endian in memory of `allocator`'s, which the caller owns.
/// Refused before decoding when its channels or rate are what no clip may have.
pub fn bake(allocator: std.mem.Allocator, source: []const u8) BakeError!SoundClip {
    var channels: u32 = undefined;
    var rate: u32 = undefined;
    const samples: []i16 = if (std.mem.startsWith(u8, source, "RIFF")) samples: {
        const sound = try wav.read(source);
        channels = sound.channels;
        rate = sound.rate;
        try checkStream(channels, rate);
        const samples = try allocator.alloc(i16, @as(usize, sound.frame_count) * channels);
        sound.decode(samples);
        break :samples samples;
    } else if (std.mem.startsWith(u8, source, "OggS")) samples: {
        const vorbis = try Vorbis.open(source);
        defer vorbis.close();
        channels = vorbis.info().channels;
        rate = vorbis.info().rate;
        try checkStream(channels, rate);
        break :samples try vorbis.decode(allocator);
    } else return error.SoundSourceUnrecognized;
    defer allocator.free(samples);

    if (samples.len == 0) return error.SoundEmpty;
    const bytes = try allocator.alloc(u8, 2 * samples.len);
    for (samples, 0..) |sample, index| std.mem.writeInt(i16, bytes[2 * index ..][0..2], sample, .little);
    return .{
        .format = .pcm_s16,
        .channels = @intCast(channels),
        .rate = rate,
        // A WAV's data chunk holds less than 4 GiB, and a Vorbis stream's length is its last page's `u32`.
        .frame_count = @intCast(samples.len / channels),
        .samples = bytes,
    };
}

fn checkStream(channels: u32, rate: u32) error{ SoundChannelsUnsupported, SoundRateOutOfRange }!void {
    if (channels == 0 or channels > SoundClip.max_channels) return error.SoundChannelsUnsupported;
    if (rate < SoundClip.min_rate or rate > SoundClip.max_rate) return error.SoundRateOutOfRange;
}

/// A canonical 16-bit PCM WAV of `channels` at `rate` holding `samples`, in `buffer`.
fn writeTestWav(buffer: []u8, channels: u16, rate: u32, samples: []const i16) []const u8 {
    var writer: std.Io.Writer = .fixed(buffer);
    const data_size: u32 = @intCast(samples.len * 2);
    writer.writeAll("RIFF") catch unreachable;
    writer.writeInt(u32, 36 + data_size, .little) catch unreachable;
    writer.writeAll("WAVEfmt ") catch unreachable;
    for ([_]u32{ 16, 1 | @as(u32, channels) << 16, rate, rate * channels * 2, @as(u32, channels * 2) | 16 << 16 }) |field| {
        writer.writeInt(u32, field, .little) catch unreachable;
    }
    writer.writeAll("data") catch unreachable;
    writer.writeInt(u32, data_size, .little) catch unreachable;
    for (samples) |sample| writer.writeInt(i16, sample, .little) catch unreachable;
    return writer.buffered();
}

test "a WAV is baked to a clip of its frames, at its own rate, that the format reads back the same" {
    var buffer: [128]u8 = undefined;
    const source = writeTestWav(&buffer, 2, 11_025, &.{ 100, -100, 32767, -32768, 0, 1 });
    const clip = try bake(std.testing.allocator, source);
    defer std.testing.allocator.free(clip.samples);
    try std.testing.expectEqual(@as(u8, 2), clip.channels);
    try std.testing.expectEqual(@as(u32, 11_025), clip.rate);
    try std.testing.expectEqual(@as(u32, 3), clip.frame_count);

    var written: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer written.deinit();
    try clip.write(&written.writer);
    const read = try SoundClip.parse(written.written());
    var samples: [6]i16 = undefined;
    read.readSamples(&samples);
    try std.testing.expectEqualSlices(i16, &.{ 100, -100, 32767, -32768, 0, 1 }, &samples);
}

test "a source of neither format, more than two channels, a rate the mixer lacks and no frame are refused by name" {
    var buffer: [128]u8 = undefined;
    try std.testing.expectError(error.SoundSourceUnrecognized, bake(std.testing.allocator, "fLaC\x00\x00\x00\x22"));
    try std.testing.expectError(error.SoundChannelsUnsupported, bake(std.testing.allocator, writeTestWav(&buffer, 3, 22_050, &.{ 1, 2, 3 })));
    for ([_]u32{ SoundClip.min_rate - 1, SoundClip.max_rate + 1 }) |rate| {
        try std.testing.expectError(error.SoundRateOutOfRange, bake(std.testing.allocator, writeTestWav(&buffer, 1, rate, &.{1})));
    }
    try std.testing.expectError(error.SoundEmpty, bake(std.testing.allocator, writeTestWav(&buffer, 1, 22_050, &.{})));
    // Each format's own refusals pass through by their names.
    try std.testing.expectError(error.WavUnrecognized, bake(std.testing.allocator, "RIFF\x04\x00\x00\x00AVI "));
    try std.testing.expectError(error.VorbisUnrecognized, bake(std.testing.allocator, "OggS but no page"));
}

test {
    _ = @import("wav.zig");
    _ = @import("Vorbis.zig");
}

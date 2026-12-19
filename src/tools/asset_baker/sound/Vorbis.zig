//! An Ogg Vorbis stream, through `vorbis_shim.c` — stb_vorbis behind a narrow C interface, its
//! functions declared here by hand.

const std = @import("std");

const Vorbis = @This();

handle: *Stream,

const Stream = opaque {};

extern fn egg9_vorbis_open(data: [*]const u8, size: c_int, out: **Stream) c_int;
extern fn egg9_vorbis_close(stream: *Stream) void;
extern fn egg9_vorbis_info(stream: *Stream, channels: *c_int, rate: *c_uint) void;
extern fn egg9_vorbis_decode(stream: *Stream, samples: [*]i16, capacity: c_int) c_int;
extern fn egg9_vorbis_length(stream: *Stream) c_uint;
extern fn egg9_vorbis_fault(stream: *Stream) c_int;

/// What `open` fails with: bytes that are no Ogg Vorbis stream stb_vorbis reads — another codec in an
/// Ogg, say — a file larger than it can address, and out of memory.
pub const OpenError = std.mem.Allocator.Error || error{ VorbisFileTooLarge, VorbisUnrecognized };

/// `bytes` must outlive the stream: its pages are read in place.
pub fn open(bytes: []const u8) OpenError!Vorbis {
    const size = std.math.cast(c_int, bytes.len) orelse return error.VorbisFileTooLarge;
    var handle: *Stream = undefined;
    return switch (egg9_vorbis_open(bytes.ptr, size, &handle)) {
        0 => .{ .handle = handle },
        1 => error.VorbisUnrecognized,
        2 => error.OutOfMemory,
        else => unreachable,
    };
}

pub fn close(self: Vorbis) void {
    egg9_vorbis_close(self.handle);
}

/// The stream's channels, each frame's samples, and its rate in frames per second, as its header says.
pub const Info = struct { channels: u32, rate: u32 };

pub fn info(self: Vorbis) Info {
    var channels: c_int = 0;
    var rate: c_uint = 0;
    egg9_vorbis_info(self.handle, &channels, &rate);
    return .{ .channels = @intCast(channels), .rate = rate };
}

/// What `decode` fails with: a stream cut short or corrupt, and out of memory.
pub const DecodeError = std.mem.Allocator.Error || error{VorbisStreamInvalid};

/// Every frame, its channels' samples interleaved, from the start: the caller owns the result. A stream
/// is whole only when it decodes to exactly the frames its last page counts; one cut inside a page has
/// no last page stb can find, and is refused as one that faults while decoding is
/// (`error.VorbisStreamInvalid`).
pub fn decode(self: Vorbis, allocator: std.mem.Allocator) DecodeError![]i16 {
    const channels = self.info().channels;
    var samples: std.ArrayList(i16) = .empty;
    errdefer samples.deinit(allocator);
    while (true) {
        const room = try samples.addManyAsSlice(allocator, 4096 * channels);
        const frames: usize = @intCast(egg9_vorbis_decode(self.handle, room.ptr, @intCast(room.len)));
        samples.shrinkRetainingCapacity(samples.items.len - room.len + frames * channels);
        if (frames == 0) break;
    }
    switch (egg9_vorbis_fault(self.handle)) {
        0 => {},
        1 => return error.VorbisStreamInvalid,
        2 => return error.OutOfMemory,
        else => unreachable,
    }
    const length = egg9_vorbis_length(self.handle);
    if (length == 0 or samples.items.len != @as(usize, length) * channels) return error.VorbisStreamInvalid;
    return samples.toOwnedSlice(allocator);
}

test "bytes that are no Vorbis stream, or more than stb_vorbis addresses, are refused by name" {
    try std.testing.expectError(error.VorbisUnrecognized, open("not an ogg file"));
    // An Ogg page whose packet is no Vorbis header — Opus's, say.
    try std.testing.expectError(error.VorbisUnrecognized, open("OggS\x00\x02" ++ @as([22]u8, @splat(0)) ++ "\x01\x13OpusHead\x01\x02\x38\x01\x80\xbb\x00\x00\x00\x00\x00"));
    // Refused on its length alone, before a byte is read: no file that large is made for the test.
    const four: [4]u8 = .{ 'O', 'g', 'g', 'S' };
    const huge = @as([*]const u8, &four)[0 .. @as(usize, std.math.maxInt(c_int)) + 1];
    try std.testing.expectError(error.VorbisFileTooLarge, open(huge));
}

test "the fixture's tone is decoded to every frame its last page counts, each channel its own" {
    // `tests/assets/sounds/tone.ogg`: 4410 stereo frames at 44.1 kHz of a 441 Hz sine at 12000 of
    // 32767, the right channel the left's negative. Vorbis is lossy, so each sample is held to the sine
    // within a bound rather than exactly; left and right swapped, or the rate read wrong, miss it by
    // the sine's whole height.
    const vorbis = try open(@embedFile("vorbis_fixture"));
    defer vorbis.close();
    try std.testing.expectEqual(Info{ .channels = 2, .rate = 44_100 }, vorbis.info());
    const samples = try vorbis.decode(std.testing.allocator);
    defer std.testing.allocator.free(samples);
    try std.testing.expectEqual(@as(usize, 2 * 4410), samples.len);
    var worst: f64 = 0;
    for (0..4410) |frame| {
        const expected = 12000 * @sin(2 * std.math.pi * 441 * @as(f64, @floatFromInt(frame)) / 44_100);
        worst = @max(worst, @abs(@as(f64, @floatFromInt(samples[2 * frame])) - expected));
        worst = @max(worst, @abs(@as(f64, @floatFromInt(samples[2 * frame + 1])) + expected));
    }
    try std.testing.expect(worst < 600);
}

test "a stream cut inside its last page is refused, not decoded short" {
    // Cut 400 bytes into the fixture's one page of audio: stb decodes the packets that are whole and
    // stops, with no fault of its own, so only the count the last page carries says frames are missing.
    const fixture = @embedFile("vorbis_fixture");
    const vorbis = try open(fixture[0 .. fixture.len - 400]);
    defer vorbis.close();
    try std.testing.expectError(error.VorbisStreamInvalid, vorbis.decode(std.testing.allocator));
}

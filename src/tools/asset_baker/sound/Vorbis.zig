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
/// Ogg, say, or headers that are corrupt — a file larger than it can address, and out of memory.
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

test "a comment header's length that is negative, overflows or runs past its packet is refused by name, not as out of memory" {
    // The fixture's comment header: its vendor string's length at 110, the string at 114, its count of
    // comments, none, at 166 and the packet's last byte at 170, its framing bit.
    const Edit = struct { at: usize, bytes: []const u8 };
    const cases = [_][]const Edit{
        // A vendor string of -1 bytes, whose terminator's byte stb allocates as none: out of memory.
        &.{.{ .at = 110, .bytes = "\xff\xff\xff\xff" }},
        // Of 2^31 - 1, whose terminator overflows an int.
        &.{.{ .at = 110, .bytes = "\xff\xff\xff\x7f" }},
        // Of 1000, inside the file but past the packet: the count after it read past the packet's end.
        &.{.{ .at = 110, .bytes = "\xe8\x03\x00\x00" }},
        // -1 comments, and more than the file has bytes for.
        &.{.{ .at = 166, .bytes = "\xff\xff\xff\xff" }},
        &.{.{ .at = 166, .bytes = "\x00\x00\x00\x40" }},
        // A vendor string of 40 bytes and one comment after it, of 2^31 - 1 bytes, then of 100, past
        // the packet: the last comment's bytes read past its end, then a framing bit there.
        &.{ .{ .at = 110, .bytes = "\x28\x00\x00\x00" }, .{ .at = 154, .bytes = "\x01\x00\x00\x00\xff\xff\xff\x7f" } },
        &.{ .{ .at = 110, .bytes = "\x28\x00\x00\x00" }, .{ .at = 154, .bytes = "\x01\x00\x00\x00\x64\x00\x00\x00" } },
    };
    for (cases) |edits| {
        var bytes = @embedFile("vorbis_fixture").*;
        for (edits) |edit| @memcpy(bytes[edit.at..][0..edit.bytes.len], edit.bytes);
        try std.testing.expectError(error.VorbisUnrecognized, open(&bytes));
    }
}

test "a codebook of no entries is refused by name, not as out of memory" {
    // The fixture's first codebook, at 179: its sync pattern, a dimension and 8 entries, at 184 — made
    // none, whose table of no bytes stb allocates as none.
    var bytes = @embedFile("vorbis_fixture").*;
    try std.testing.expectEqualSlices(u8, "BCV\x01\x00\x08\x00\x00", bytes[179..187]);
    @memset(bytes[184..187], 0);
    try std.testing.expectError(error.VorbisUnrecognized, open(&bytes));
}

test "a codebook whose lookup values' power is past what a double holds is refused by name" {
    // One byte of the fixture's setup header edited, at 2804: a codebook of 81 entries in 40450
    // dimensions, whose lookup values stb finds by a power of that many — infinite, converted to an int.
    var bytes = @embedFile("vorbis_fixture").*;
    bytes[2804] = 0xcf;
    try std.testing.expectError(error.VorbisUnrecognized, open(&bytes));
}

test "a codeword of 31 bits is searched for without overflow, and the stream refused once decoding faults" {
    // Two bytes of the fixture's setup header edited, at 780 and 782: a small codebook given a codeword
    // 31 bits long, which its linear search masks the accumulator by. The audio then fails to decode.
    var bytes = @embedFile("vorbis_fixture").*;
    bytes[780] = 0x0a;
    bytes[782] = 0x7a;
    const vorbis = try open(&bytes);
    defer vorbis.close();
    try std.testing.expectError(error.VorbisStreamInvalid, vorbis.decode(std.testing.allocator));
}

test "a sample decoded far out of range is converted to 16 bits without overflow, every frame kept" {
    // One byte of the fixture's audio edited, at 3105: a packet decoding to a sample whose conversion
    // to 16 bits overflows an int unless done as the unsigned arithmetic it wraps as. Every frame is
    // still there, and kept.
    var bytes = @embedFile("vorbis_fixture").*;
    bytes[3105] = 0xc5;
    const vorbis = try open(&bytes);
    defer vorbis.close();
    const samples = try vorbis.decode(std.testing.allocator);
    defer std.testing.allocator.free(samples);
    try std.testing.expectEqual(@as(usize, 2 * 4410), samples.len);
}

test "any stream is refused by name or decoded to exactly the frames its last page counts" {
    // A trap in stb's C, out of memory reported for what the bytes say, or a stream decoded short fails
    // here: the file is the user's. The input is the fixture edited; the corpus's empty input is the
    // fixture unedited.
    try std.testing.fuzz({}, decodeEditedVorbis, .{ .corpus = &.{""} });
}

fn decodeEditedVorbis(_: void, smith: *std.testing.Smith) anyerror!void {
    var buffer = @embedFile("vorbis_fixture").*;
    for (0..smith.valueRangeAtMost(u8, 0, 8)) |_| {
        const at = smith.index(buffer.len);
        const len = @min(smith.valueRangeAtMost(u8, 1, 4), buffer.len - at);
        smith.bytes(buffer[at..][0..len]);
    }
    const bytes = buffer[0 .. buffer.len - smith.valueRangeAtMost(u32, 0, buffer.len)];

    const vorbis = open(bytes) catch |err| switch (err) {
        error.VorbisUnrecognized => return,
        error.VorbisFileTooLarge, error.OutOfMemory => return err,
    };
    defer vorbis.close();
    const channels = vorbis.info().channels;
    try std.testing.expect(channels >= 1);
    const samples = vorbis.decode(std.testing.allocator) catch |err| switch (err) {
        error.VorbisStreamInvalid => return,
        error.OutOfMemory => return err,
    };
    defer std.testing.allocator.free(samples);
    try std.testing.expectEqual(@as(usize, egg9_vorbis_length(vorbis.handle)) * channels, samples.len);
}

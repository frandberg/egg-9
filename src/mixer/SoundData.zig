//! A sound's frames as the mixer keeps them: copied from what `createSound` was handed, owned by the
//! app's thread, which frees them once the audio thread has let them go, and read by the audio thread
//! while any voice plays them.

const std = @import("std");

const SoundData = @This();

/// One or two.
channels: u8,
/// Frames per second.
rate: u32,
/// Interleaved, `channels` a frame; never empty.
samples: []const i16,

pub fn frameCount(self: *const SoundData) usize {
    return self.samples.len / self.channels;
}

/// Frame `index`'s samples, -1 to 1, a mono frame's in both. Silence before the first frame and after
/// the last, or, `looping`, the frame `index` reaches round the sound.
pub fn frameAt(self: *const SoundData, index: i64, looping: bool) [2]f32 {
    const frames: i64 = @intCast(self.frameCount());
    const at = if (looping) @mod(index, frames) else if (index < 0 or index >= frames) return .{ 0, 0 } else index;
    const first: usize = @intCast(at * self.channels);
    const left = toFloat(self.samples[first]);
    const right = if (self.channels == 2) toFloat(self.samples[first + 1]) else left;
    return .{ left, right };
}

fn toFloat(sample: i16) f32 {
    return @as(f32, @floatFromInt(sample)) / 32768;
}

test "a frame is its samples, a mono one in both channels, and silence outside the sound" {
    const stereo: SoundData = .{ .channels = 2, .rate = 48_000, .samples = &.{ 16384, -16384, 8192, -32768 } };
    try std.testing.expectEqual([2]f32{ 0.5, -0.5 }, stereo.frameAt(0, false));
    try std.testing.expectEqual([2]f32{ 0.25, -1 }, stereo.frameAt(1, false));
    try std.testing.expectEqual([2]f32{ 0, 0 }, stereo.frameAt(2, false));
    try std.testing.expectEqual([2]f32{ 0, 0 }, stereo.frameAt(-1, false));

    const mono: SoundData = .{ .channels = 1, .rate = 48_000, .samples = &.{ 16384, 8192, 4096 } };
    try std.testing.expectEqual(3, mono.frameCount());
    try std.testing.expectEqual([2]f32{ 0.25, 0.25 }, mono.frameAt(1, false));
}

test "a sound may be longer than a u32 counts" {
    // Only its length is read: the frames past the first are never touched.
    const first: [1]i16 = .{16384};
    const many: [*]const i16 = &first;
    const frames = @as(usize, std.math.maxInt(u32)) + 10;
    const long: SoundData = .{ .channels = 1, .rate = 48_000, .samples = many[0..frames] };
    try std.testing.expectEqual(frames, long.frameCount());
    try std.testing.expectEqual([2]f32{ 0.5, 0.5 }, long.frameAt(0, false));
    try std.testing.expectEqual([2]f32{ 0, 0 }, long.frameAt(@intCast(frames), false));
}

test "a looping sound's frames go round it, before its first too" {
    const mono: SoundData = .{ .channels = 1, .rate = 48_000, .samples = &.{ 16384, 8192, 4096 } };
    try std.testing.expectEqual([2]f32{ 0.5, 0.5 }, mono.frameAt(3, true));
    try std.testing.expectEqual([2]f32{ 0.125, 0.125 }, mono.frameAt(-1, true));
    try std.testing.expectEqual([2]f32{ 0.25, 0.25 }, mono.frameAt(7, true));
}

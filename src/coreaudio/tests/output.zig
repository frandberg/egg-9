//! The default output on this machine's real device: `zig build test-audio`. Every test renders
//! silence, so nothing is heard while they run.

const std = @import("std");
const darwin = @import("darwin");
const Output = @import("../Output.zig");

const audiotoolbox = darwin.audiotoolbox;
const types = darwin.coreaudiotypes;

/// The format the tests ask for: the mixer's, 48 kHz stereo.
const rate = 48_000;
const channels = 2;

/// Silence, counting what it is asked for — written on Core Audio's thread, read on the test's.
const Silence = struct {
    calls: std.atomic.Value(usize) = .init(0),
    samples: std.atomic.Value(usize) = .init(0),
    /// Calls handed a part of a frame, which `Output` never makes.
    partial_frames: std.atomic.Value(usize) = .init(0),

    fn render(self: *Silence) Output.Render {
        return .{ .ctx = self, .call = &call };
    }

    fn call(ctx: *anyopaque, out: []f32) void {
        const self: *Silence = @ptrCast(@alignCast(ctx));
        @memset(out, 0);
        if (out.len % channels != 0) _ = self.partial_frames.fetchAdd(1, .monotonic);
        _ = self.samples.fetchAdd(out.len, .monotonic);
        _ = self.calls.fetchAdd(1, .release);
    }
};

/// The default output for `silence`, or `error.SkipZigTest`, after printing why, on a machine with no
/// output device. A skip is reported by the runner as a skip, never as a pass.
fn openOutput(silence: *Silence) !Output {
    return Output.init(.{ .rate = rate, .channels = channels, .render = silence.render() }) catch |err| switch (err) {
        error.OutputDeviceMissing => {
            std.debug.print("\nSKIPPING audio output tests: {t}.\n", .{err});
            return error.SkipZigTest;
        },
        else => |e| return e,
    };
}

/// Wait up to two seconds for `silence` to have been called more than `calls` times.
fn waitForCallsPast(silence: *Silence, calls: usize) !void {
    for (0..200) |_| {
        if (silence.calls.load(.acquire) > calls) return;
        try std.Io.sleep(std.testing.io, .fromMilliseconds(10), .awake);
    }
    return error.TestOutputNeverCalled;
}

test "the default output takes the format it was made for: 48 kHz stereo f32, interleaved" {
    var silence: Silence = .{};
    var output = try openOutput(&silence);
    defer output.deinit();

    var format: types.StreamBasicDescription = undefined;
    var size: u32 = @sizeOf(types.StreamBasicDescription);
    try std.testing.expectEqual(0, audiotoolbox.unitGetProperty(output.unit, audiotoolbox.unit_property_stream_format, audiotoolbox.unit_scope_input, 0, &format, &size));
    try std.testing.expectEqual(rate, format.m_sample_rate);
    try std.testing.expectEqual(types.format_linear_pcm, format.m_format_id);
    try std.testing.expectEqual(types.format_flags_native_float_packed, format.m_format_flags);
    try std.testing.expectEqual(channels, format.m_channels_per_frame);
    try std.testing.expectEqual(32, format.m_bits_per_channel);
    try std.testing.expectEqual(channels * @sizeOf(f32), format.m_bytes_per_frame);
    try std.testing.expectEqual(1, format.m_frames_per_packet);
}

test "the default output calls its render with whole frames while started, never once stopped, and again once restarted" {
    var silence: Silence = .{};
    var output = try openOutput(&silence);
    defer output.deinit();
    try std.testing.expectEqual(0, silence.calls.load(.acquire));

    try output.start();
    try waitForCallsPast(&silence, 0);
    output.stop();
    // Stopped, no call is running and none comes.
    const stopped_at = silence.calls.load(.acquire);
    try std.testing.expect(silence.samples.load(.monotonic) > 0);
    try std.Io.sleep(std.testing.io, .fromMilliseconds(50), .awake);
    try std.testing.expectEqual(stopped_at, silence.calls.load(.acquire));

    try output.start();
    try waitForCallsPast(&silence, stopped_at);
    output.stop();
    try std.testing.expectEqual(0, silence.partial_frames.load(.monotonic));
}

test "a format the unit cannot take is refused by name" {
    var silence: Silence = .{};
    // Probes for a device first, so a machine with none skips rather than failing here.
    var output = try openOutput(&silence);
    output.deinit();

    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    // Ten million frames a second: far past any rate the unit converts from.
    try std.testing.expectError(error.OutputFormatUnsupported, Output.init(.{ .rate = 10_000_000, .channels = channels, .render = silence.render() }));
    // So many channels that a frame's bytes overflow: refused before the unit is asked.
    try std.testing.expectError(error.OutputFormatUnsupported, Output.init(.{ .rate = 48_000, .channels = std.math.maxInt(u32), .render = silence.render() }));
}

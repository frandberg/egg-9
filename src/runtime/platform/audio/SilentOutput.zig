//! The output nothing hears: the mixer rendered on the program's own thread, once a frame, for the time
//! since the last frame, into a buffer it discards. Its voices advance and end at the pace a device
//! would play them, its calls are taken, and what it reports is collected by `pump`, as with a device;
//! nothing is heard. What a headless run plays through, and a machine with no output device
//! (`src/runtime/CLAUDE.md`, the silent output).

const std = @import("std");
const Mixer = @import("mixer").Mixer;

const Duration = std.Io.Duration;
const Timestamp = std.Io.Timestamp;

const SilentOutput = @This();

/// What it renders: the runtime's mixer, which outlives it.
mixer: *Mixer,
/// The latest time `advance` was handed; `null` before the first call.
last: ?Timestamp = null,
/// What the time rendered holds past its whole frames, in frames times nanoseconds a second: carried
/// to the next call, so the frames rendered keep to the time passed however finely frames cut it.
carried: u64 = 0,

/// The most time one call renders: a gap longer — a program stopped in a debugger — renders this
/// much, so the frame after it is not spent mixing what nobody hears.
pub const max_gap: Duration = .fromMilliseconds(1000);

/// The most frames one call of the mixer's `render` writes: the scratch buffer's, on the stack.
const block_frames = 512;

pub fn init(mixer: *Mixer) SilentOutput {
    return .{ .mixer = mixer };
}

/// Render the frames from the latest call to `now` — the time a frame is handed, so on a simulated
/// clock the clock's — on the app's thread, once a frame before `pump`. The first call renders none:
/// time is counted from the first frame. A time before the latest renders none and changes nothing.
pub fn advance(self: *SilentOutput, now: Timestamp) void {
    const last = self.last orelse {
        self.last = now;
        return;
    };
    if (now.nanoseconds < last.nanoseconds) return;
    self.last = now;
    const gap: u64 = @intCast(@min(last.durationTo(now).nanoseconds, max_gap.nanoseconds));
    const total = gap * Mixer.rate + self.carried;
    var frames = total / std.time.ns_per_s;
    self.carried = total % std.time.ns_per_s;
    var scratch: [block_frames * Mixer.channels]f32 = undefined;
    while (frames > 0) {
        const count: usize = @intCast(@min(frames, block_frames));
        self.mixer.render(scratch[0 .. count * Mixer.channels]);
        frames -= count;
    }
}

const testing = std.testing;
const core = @import("core");

fn at(microseconds: i64) Timestamp {
    return .fromNanoseconds(@as(i96, microseconds) * std.time.ns_per_us);
}

/// A one-shot of `samples`, one channel at the mixer's rate, played into the root: a voice of exactly
/// `samples.len` frames, ending in the render that takes its last.
fn playOneShot(audio: core.Audio, samples: []const i16) core.Audio.Error!core.Audio.Voice.Handle {
    const sound = try audio.createSound(.{ .channels = 1, .rate = Mixer.rate, .samples = samples });
    return audio.play(.{ .sound = sound });
}

// Without the render a headless frame does, a voice never ends: its slot is never given back, and a
// program that plays a sound a step runs out of voices.
test "a one-shot ends by the time passed, and its slot comes back" {
    // One voice, so its slot coming back is a second `play` taken.
    var mixer: Mixer = try .init(testing.allocator, .{ .max_voices = 1 });
    defer mixer.deinit();
    const audio = mixer.audio();
    var output: SilentOutput = .init(&mixer);

    output.advance(at(0));
    // 10 ms of frames.
    const samples: [Mixer.rate / 100]i16 = @splat(1000);
    const voice = try playOneShot(audio, &samples);
    try testing.expectError(error.VoiceCapacityExceeded, playOneShot(audio, &samples));

    // 5 ms in: still playing, its slot still taken.
    output.advance(at(5_000));
    mixer.pump();
    try testing.expect(audio.isPlaying(voice));
    try testing.expectError(error.VoiceCapacityExceeded, playOneShot(audio, &samples));

    // 20 ms in: ended, collected by `pump`, and its slot another voice's.
    output.advance(at(20_000));
    mixer.pump();
    try testing.expect(!audio.isPlaying(voice));
    _ = try playOneShot(audio, &samples);
}

// The simulated clock hands frame k the time k steps (`loop.Run.Clock.simulated`): each frame after
// the first renders one step's frames exactly, neither one more nor one fewer, so a headless run's
// audio is the same on every run.
test "on a clock a step a frame, each frame after the first renders exactly a step's frames" {
    var mixer: Mixer = try .init(testing.allocator, .{ .max_voices = 2 });
    defer mixer.deinit();
    const audio = mixer.audio();
    var output: SilentOutput = .init(&mixer);

    // A step of 20 ms is 960 frames at 48 kHz.
    const step_us = 20_000;
    const step_frames = Mixer.rate / 50;
    output.advance(at(0));
    // Two steps of frames, and one frame more.
    const two_steps: [2 * step_frames]i16 = @splat(1000);
    const past_two_steps: [2 * step_frames + 1]i16 = @splat(1000);
    const ends = try playOneShot(audio, &two_steps);
    const outlasts = try playOneShot(audio, &past_two_steps);

    output.advance(at(step_us));
    mixer.pump();
    try testing.expect(audio.isPlaying(ends));
    output.advance(at(2 * step_us));
    mixer.pump();
    // A frame fewer a step, and the first would play on; a frame more, and the second would end.
    try testing.expect(!audio.isPlaying(ends));
    try testing.expect(audio.isPlaying(outlasts));
    output.advance(at(3 * step_us));
    mixer.pump();
    try testing.expect(!audio.isPlaying(outlasts));
}

test "frames too short to render a frame alone add up to the time passed" {
    var mixer: Mixer = try .init(testing.allocator, .{ .max_voices = 1 });
    defer mixer.deinit();
    const audio = mixer.audio();
    var output: SilentOutput = .init(&mixer);

    output.advance(at(0));
    const samples: [Mixer.rate / 100]i16 = @splat(1000);
    const voice = try playOneShot(audio, &samples);
    // 20 ms in steps of 7 µs, a third of a frame each: none renders a frame alone, so without what is
    // carried the voice would never end.
    var now: i64 = 0;
    while (now < 20_000) {
        now += 7;
        output.advance(at(now));
    }
    mixer.pump();
    try testing.expect(!audio.isPlaying(voice));
}

// A display's frame is timed ahead of the clock, and a timer's after it comes earlier: a time before the
// latest rendering its distance, or taken as the latest, would play voices ahead of the program's time.
test "a time before the latest renders nothing and keeps the latest" {
    var mixer: Mixer = try .init(testing.allocator, .{ .max_voices = 1 });
    defer mixer.deinit();
    const audio = mixer.audio();
    var output: SilentOutput = .init(&mixer);

    output.advance(at(1_000_000));
    // 950 ms of frames.
    const samples = try testing.allocator.alloc(i16, Mixer.rate * 95 / 100);
    defer testing.allocator.free(samples);
    @memset(samples, 1000);
    const voice = try playOneShot(audio, samples);

    output.advance(at(0));
    mixer.pump();
    try testing.expect(audio.isPlaying(voice));
    // 900 ms past the latest kept: still playing. Taken as the latest, the time before would make this
    // 1.9 s, and the voice would end.
    output.advance(at(1_900_000));
    mixer.pump();
    try testing.expect(audio.isPlaying(voice));
    output.advance(at(2_000_000));
    mixer.pump();
    try testing.expect(!audio.isPlaying(voice));
}

test "a gap past the most renders the most" {
    var mixer: Mixer = try .init(testing.allocator, .{ .max_voices = 1 });
    defer mixer.deinit();
    const audio = mixer.audio();
    var output: SilentOutput = .init(&mixer);

    output.advance(at(0));
    // A second and a half of frames.
    const samples = try testing.allocator.alloc(i16, Mixer.rate * 3 / 2);
    defer testing.allocator.free(samples);
    @memset(samples, 1000);
    const voice = try playOneShot(audio, samples);

    // An hour later: a second rendered, so the voice is half a second from its end.
    output.advance(at(std.time.us_per_hour));
    mixer.pump();
    try testing.expect(audio.isPlaying(voice));
    output.advance(at(std.time.us_per_hour + 600_000));
    mixer.pump();
    try testing.expect(!audio.isPlaying(voice));
}

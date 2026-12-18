//! The mixer's audio-thread side: its voices and buses, which commands change and `render` mixes into
//! the output, a block at a time.
//!
//! **Nothing here allocates, locks, logs or waits once `init` returns**, and no input reaches a panic:
//! it runs on the platform's real-time audio thread (`src/mixer/CLAUDE.md`).

const std = @import("std");
const math = @import("math");
const core = @import("core");
const command = @import("command.zig");
const resample = @import("resample.zig");
const spatial = @import("spatial.zig");
const Ring = @import("ring.zig").Ring;
const SoundData = @import("SoundData.zig");

const Voice = core.Audio.Voice;
const Command = command.Command;
const Event = command.Event;
const BusIndex = command.BusIndex;
const Events = Ring(Event);

const Graph = @This();

/// The mixer's rate, in frames per second: every voice is resampled to it, and the output converts it
/// to the device's.
pub const rate = 48_000;
/// Left and right, interleaved in what `render` writes.
pub const channels = 2;
/// The frames mixed with one set of gains, each gain moving linearly across them: long enough to cost
/// little, short enough that a change is heard at once and never as a step. Blocks follow one another
/// across `render` calls of any length.
pub const block_frames = 128;
/// The root bus's slot, made with the graph and never destroyed.
pub const root_bus: BusIndex = 0;

voices: []VoiceState,
buses: []BusState,
/// Each bus's gain through every bus above it, mute included, at the end of the block being mixed.
chain_gains: []f32,
/// Whether a bus, or one above it, is paused, in the `render` being mixed.
chain_paused: []bool,
/// How many frames of the block being mixed earlier `render` calls mixed: the next call goes on from
/// there.
block_offset: u32 = 0,
/// How many times an end or a release has had to wait for room in the event ring: the app's thread
/// collecting less often than the audio thread fills it. Read from the app's thread.
waits: std.atomic.Value(u32) = .init(0),

const VoiceState = struct {
    /// Playing or paused; a free slot is not.
    active: bool = false,
    /// Ended, its event waiting for room in the ring: the slot stays the app's thread's until it is told.
    ended_unreported: bool = false,
    /// The generation the app's thread gave its slot, which a command must name.
    generation: u32 = 0,
    sound: *const SoundData = undefined,
    bus: BusIndex = root_bus,
    /// Where it is in its sound, in the sound's frames.
    position: f64 = 0,
    /// How far each of the mixer's frames moves it: the sound's rate × the pitch over the mixer's.
    step: f64 = 1,
    looping: bool = false,
    paused: bool = false,
    volume: Ramp = .{},
    /// Its fade, 0 to 1: rising after a fade-in, falling to its end after a stop.
    fade: Ramp = .{},
    /// Stopped: it ends when its fade reaches zero.
    stopping: bool = false,
    pan: f32 = 0,
    /// Where it is, if it is placed.
    placement: ?math.Vec3f = null,
    spatial: Voice.Spatial = .{},
    /// Its gain in each channel — its pan by its buses — at the start and the end of the block being
    /// mixed, moved linearly between.
    gains_from: [2]f32 = .{ 0, 0 },
    gains_to: [2]f32 = .{ 0, 0 },
};

const BusState = struct {
    alive: bool = false,
    parent: BusIndex = root_bus,
    volume: Ramp = .{},
    muted: bool = false,
    paused: bool = false,
    /// What the placed voices under it hear, unless a bus between has one of its own. The root's is
    /// the origin, facing +z, until one is set.
    listener: ?math.Transform3D = null,
};

/// A value moving linearly to a target over a number of frames, landing on it exactly.
const Ramp = struct {
    value: f32 = 1,
    target: f32 = 1,
    step: f32 = 0,
    remaining: u32 = 0,

    fn moveTo(self: *Ramp, target: f32, frames: u32) void {
        self.target = target;
        if (frames == 0) {
            self.value = target;
            self.remaining = 0;
        } else {
            self.step = (target - self.value) / @as(f32, @floatFromInt(frames));
            self.remaining = frames;
        }
    }

    /// Move `frames` frames on: by the step, or onto the target exactly where it ends.
    fn advance(self: *Ramp, frames: u32) void {
        if (self.remaining == 0) return;
        if (frames >= self.remaining) {
            self.value = self.target;
            self.remaining = 0;
        } else {
            self.value += self.step * @as(f32, @floatFromInt(frames));
            self.remaining -= frames;
        }
    }
};

/// A graph of `max_voices` voices and `max_buses` buses, the root bus among them, holding everything it
/// will ever touch.
pub fn init(allocator: std.mem.Allocator, max_voices: u32, max_buses: BusIndex) std.mem.Allocator.Error!Graph {
    std.debug.assert(max_buses >= 1);
    const voices = try allocator.alloc(VoiceState, max_voices);
    errdefer allocator.free(voices);
    @memset(voices, .{});
    const buses = try allocator.alloc(BusState, max_buses);
    errdefer allocator.free(buses);
    @memset(buses, .{});
    buses[root_bus] = .{ .alive = true, .listener = .identity };
    const chain_gains = try allocator.alloc(f32, max_buses);
    errdefer allocator.free(chain_gains);
    @memset(chain_gains, 0);
    const chain_paused = try allocator.alloc(bool, max_buses);
    @memset(chain_paused, false);
    return .{ .voices = voices, .buses = buses, .chain_gains = chain_gains, .chain_paused = chain_paused };
}

pub fn deinit(self: *Graph, allocator: std.mem.Allocator) void {
    allocator.free(self.voices);
    allocator.free(self.buses);
    allocator.free(self.chain_gains);
    allocator.free(self.chain_paused);
}

/// Carry out `cmd`, reporting what it ends into `events`. `false`, nothing done, for a command that
/// needs room in `events` there is none of — a released sound, which must report the end of every
/// voice playing it and then itself before its frames can be freed: the caller leaves it queued and
/// asks again at its next `render`. `events` holds at least one more than the graph's voices, so a release
/// always finds room once the app's thread collects.
pub fn apply(self: *Graph, cmd: Command, events: *Events) bool {
    switch (cmd) {
        .play => |desc| self.startVoice(desc),
        .stop => |stop| if (self.findVoice(stop.voice)) |voice| {
            if (stop.fade_frames == 0) {
                self.end(voice, events);
            } else {
                voice.stopping = true;
                voice.fade.moveTo(0, stop.fade_frames);
            }
        },
        .set_paused => |set| if (self.findVoice(set.voice)) |voice| {
            voice.paused = set.paused;
        },
        .set_volume => |set| if (self.findVoice(set.voice)) |voice| voice.volume.moveTo(set.volume, set.ramp_frames),
        .set_pitch => |set| if (self.findVoice(set.voice)) |voice| {
            voice.step = stepOf(voice.sound, set.pitch);
        },
        .set_pan => |set| if (self.findVoice(set.voice)) |voice| {
            voice.pan = set.pan;
        },
        .set_position => |set| if (self.findVoice(set.voice)) |voice| {
            voice.placement = set.position;
        },
        .create_bus => |create| if (create.bus < self.buses.len and create.parent < self.buses.len) {
            self.buses[create.bus] = .{ .alive = true, .parent = create.parent };
        },
        .destroy_bus => |bus| if (bus < self.buses.len and bus != root_bus) {
            self.buses[bus].alive = false;
            for (self.voices) |*voice| {
                if (voice.active and voice.bus == bus) self.end(voice, events);
            }
        },
        .set_bus_volume => |set| if (set.bus < self.buses.len) self.buses[set.bus].volume.moveTo(set.volume, set.ramp_frames),
        .set_bus_muted => |set| if (set.bus < self.buses.len) {
            self.buses[set.bus].muted = set.muted;
        },
        .set_bus_paused => |set| if (set.bus < self.buses.len) {
            self.buses[set.bus].paused = set.paused;
        },
        .set_listener => |set| if (set.bus < self.buses.len) {
            self.buses[set.bus].listener = set.listener;
        },
        .release_sound => |sound| {
            var playing: usize = 0;
            for (self.voices) |voice| {
                if (voice.active and voice.sound == sound) playing += 1;
            }
            if (events.freeCount() < playing + 1) {
                _ = self.waits.fetchAdd(1, .monotonic);
                return false;
            }
            for (self.voices) |*voice| {
                if (voice.active and voice.sound == sound) self.end(voice, events);
            }
            std.debug.assert(events.push(.{ .sound_released = sound }));
        },
    }
    return true;
}

fn startVoice(self: *Graph, desc: command.Play) void {
    if (desc.voice.index >= self.voices.len or desc.bus >= self.buses.len) return;
    const voice = &self.voices[desc.voice.index];
    voice.* = .{
        .active = true,
        .generation = desc.voice.generation,
        .sound = desc.sound,
        .bus = desc.bus,
        .step = stepOf(desc.sound, desc.pitch),
        .looping = desc.looping,
        .paused = desc.paused,
        .volume = .{ .value = desc.volume, .target = desc.volume },
        .fade = .{},
        .pan = desc.pan,
        .placement = desc.placement,
        .spatial = desc.spatial,
    };
    if (desc.fade_in_frames > 0) {
        voice.fade.value = 0;
        voice.fade.moveTo(1, desc.fade_in_frames);
    }
    // Where it means to be for the rest of the block it starts in, rather than rising from silence.
    voice.gains_to = self.gainsOf(voice, self.walkChain(desc.bus).gain);
    voice.gains_from = voice.gains_to;
}

fn stepOf(sound: *const SoundData, pitch: f32) f64 {
    return @as(f64, @floatFromInt(sound.rate)) * pitch / rate;
}

fn findVoice(self: *Graph, handle: Voice.Handle) ?*VoiceState {
    if (handle.index >= self.voices.len) return null;
    const voice = &self.voices[handle.index];
    if (!voice.active or voice.generation != handle.generation) return null;
    return voice;
}

/// End `voice` and report it, or mark it to be reported once the ring has room.
fn end(self: *Graph, voice: *VoiceState, events: *Events) void {
    voice.active = false;
    voice.stopping = false;
    const index = (@intFromPtr(voice) - @intFromPtr(self.voices.ptr)) / @sizeOf(VoiceState);
    voice.ended_unreported = !events.push(.{ .voice_ended = .{ .index = @intCast(index), .generation = voice.generation } });
    if (voice.ended_unreported) _ = self.waits.fetchAdd(1, .monotonic);
}

/// Mix the next `out.len / channels` frames into `out`, interleaved left and right, overwriting it,
/// and report into `events` every voice that ended. Any length: a block a call leaves part-mixed is
/// finished by the next.
pub fn render(self: *Graph, out: []f32, events: *Events) void {
    self.reportDeferred(events);
    @memset(out, 0);
    for (self.buses, 0..) |bus, index| {
        if (bus.alive) self.chain_paused[index] = self.walkChain(@intCast(index)).paused;
    }
    var rest = out;
    while (rest.len >= channels) {
        if (self.block_offset == 0) self.startBlock();
        const frames: u32 = @intCast(@min(rest.len / channels, block_frames - self.block_offset));
        self.mixFrames(rest[0 .. frames * channels], frames, events);
        self.block_offset = (self.block_offset + frames) % block_frames;
        rest = rest[frames * channels ..];
    }
}

/// Report the voices that ended while the ring was full, as far as it now has room.
fn reportDeferred(self: *Graph, events: *Events) void {
    for (self.voices, 0..) |*voice, index| {
        if (!voice.ended_unreported) continue;
        if (!events.push(.{ .voice_ended = .{ .index = @intCast(index), .generation = voice.generation } })) return;
        voice.ended_unreported = false;
    }
}

/// Work out the gains a block ends at: its buses' ramps a block on, and each voice's gain in each
/// channel, which the block moves to from where the last ended. A held voice keeps where it was.
fn startBlock(self: *Graph) void {
    for (self.buses) |*bus| {
        if (bus.alive) bus.volume.advance(block_frames);
    }
    for (self.buses, 0..) |bus, index| {
        if (bus.alive) self.chain_gains[index] = self.walkChain(@intCast(index)).gain;
    }
    for (self.voices) |*voice| {
        if (!voice.active) continue;
        voice.gains_from = voice.gains_to;
        if (!voice.paused and !self.chain_paused[voice.bus]) voice.gains_to = self.gainsOf(voice, self.chain_gains[voice.bus]);
    }
}

/// Mix the next `frames` frames of the block being mixed into `out`.
fn mixFrames(self: *Graph, out: []f32, frames: u32, events: *Events) void {
    for (self.voices) |*voice| {
        if (!voice.active) continue;
        if (voice.paused or self.chain_paused[voice.bus]) {
            // Held silent, a stopping voice has no fade left to hear: it ends.
            if (voice.stopping) self.end(voice, events);
            continue;
        }
        const start = voice.gains_from;
        const finish = voice.gains_to;
        // A placed stereo sound is heard from one point: its channels mixed to mono first.
        const downmix = voice.placement != null and voice.sound.channels == 2;
        const frame_count: f64 = @floatFromInt(voice.sound.frameCount());
        for (0..frames) |k| {
            const t = @as(f32, @floatFromInt(self.block_offset + k)) / block_frames;
            const envelope = voice.volume.value * voice.fade.value;
            const read = resample.frameAt(voice.sound, voice.position, voice.looping);
            const sample: [2]f32 = if (downmix) @splat((read[0] + read[1]) / 2) else read;
            out[k * channels] += sample[0] * envelope * (start[0] + (finish[0] - start[0]) * t);
            out[k * channels + 1] += sample[1] * envelope * (start[1] + (finish[1] - start[1]) * t);

            voice.volume.advance(1);
            voice.fade.advance(1);
            voice.position += voice.step;
            if (voice.position >= frame_count) {
                if (!voice.looping) {
                    self.end(voice, events);
                    break;
                }
                voice.position = @mod(voice.position, frame_count);
            }
            if (voice.stopping and voice.fade.remaining == 0) {
                self.end(voice, events);
                break;
            }
        }
    }
}

/// A voice's gain in each channel by its place or its pan, its buses' gain `chain_gain` included.
fn gainsOf(self: *const Graph, voice: *const VoiceState, chain_gain: f32) [2]f32 {
    const gains = if (voice.placement) |position|
        spatial.placedGains(self.findListener(voice.bus), position, voice.spatial)
    else if (voice.sound.channels == 1)
        spatial.equalPower(voice.pan)
    else
        spatial.balance(voice.pan);
    return .{ gains[0] * chain_gain, gains[1] * chain_gain };
}

/// The listener of the nearest bus at or above `bus` that has one: the root's, if none between does.
fn findListener(self: *const Graph, bus: BusIndex) math.Transform3D {
    var at = bus;
    for (0..self.buses.len) |_| {
        if (self.buses[at].listener) |listener| return listener;
        if (at == root_bus) break;
        at = self.buses[at].parent;
    }
    return self.buses[root_bus].listener orelse .identity;
}

/// A bus's gain through every bus above it as they are now, mute included and held at
/// `Voice.max_volume`, and whether any is paused.
fn walkChain(self: *const Graph, bus: BusIndex) struct { gain: f32, paused: bool } {
    var gain: f32 = 1;
    var paused = false;
    var at = bus;
    // Up to the root; a chain longer than there are buses is a cycle no command makes, cut short.
    for (0..self.buses.len) |_| {
        const above = self.buses[at];
        gain = @min(gain * if (above.muted) 0 else above.volume.value, Voice.max_volume);
        paused = paused or above.paused;
        if (at == root_bus) break;
        at = above.parent;
    }
    return .{ .gain = gain, .paused = paused };
}

const testing = std.testing;

/// A graph and its event ring for a test, with a ring of `event_capacity`.
const TestGraph = struct {
    graph: Graph,
    events: Events,

    fn init(event_capacity: usize) !TestGraph {
        var graph: Graph = try .init(testing.allocator, 8, 4);
        errdefer graph.deinit(testing.allocator);
        return .{ .graph = graph, .events = try .init(testing.allocator, event_capacity) };
    }

    fn deinit(self: *TestGraph) void {
        self.events.deinit(testing.allocator);
        self.graph.deinit(testing.allocator);
    }

    fn apply(self: *TestGraph, cmd: Command) !void {
        try testing.expect(self.graph.apply(cmd, &self.events));
    }

    /// The next `frames` frames, in a buffer the caller frees.
    fn render(self: *TestGraph, frames: usize) ![]f32 {
        const out = try testing.allocator.alloc(f32, frames * channels);
        self.graph.render(out, &self.events);
        return out;
    }
};

fn testPlay(index: u32, generation: u32, sound: *const SoundData) command.Play {
    return .{
        .voice = .{ .index = index, .generation = generation },
        .sound = sound,
        .bus = root_bus,
        .volume = 1,
        .pitch = 1,
        .looping = false,
        .paused = false,
        .fade_in_frames = 0,
        .pan = 0,
        .placement = null,
        .spatial = .{},
    };
}

/// A mono sound whose frame i is i / 32768: where a voice is in it reads off its output.
fn countingSamples(comptime frames: usize) [frames]i16 {
    var samples: [frames]i16 = undefined;
    for (&samples, 0..) |*sample, i| sample.* = @intCast(i);
    return samples;
}

/// What frame i of `countingSamples` plays as through an unplaced mono voice at pan 0: i / 32768 by
/// the equal-power middle, √½.
fn countingAt(i: usize) f32 {
    return @as(f32, @floatFromInt(i)) / 32768 * @cos(@as(f32, std.math.pi / 4.0));
}

test "a stereo voice at the mixer's rate plays its samples exactly, then ends and says so" {
    var t: TestGraph = try .init(8);
    defer t.deinit();
    // 200 frames of 0.5 left and -0.25 right; a stereo voice at pan 0 is its channels unchanged.
    var samples: [400]i16 = undefined;
    for (0..200) |i| {
        samples[2 * i] = 16384;
        samples[2 * i + 1] = -8192;
    }
    const sound: SoundData = .{ .channels = 2, .rate = rate, .samples = &samples };

    try t.apply(.{ .play = testPlay(3, 7, &sound) });
    const out = try t.render(300);
    defer testing.allocator.free(out);
    for (0..200) |i| {
        try testing.expectEqual(0.5, out[2 * i]);
        try testing.expectEqual(-0.25, out[2 * i + 1]);
    }
    for (out[400..]) |sample| try testing.expectEqual(0, sample);
    try testing.expectEqual(Event{ .voice_ended = .{ .index = 3, .generation = 7 } }, t.events.pop().?);
    try testing.expectEqual(null, t.events.pop());
}

test "a voice's volume, its bus's and the root's multiply" {
    var t: TestGraph = try .init(8);
    defer t.deinit();
    const sound: SoundData = .{ .channels = 2, .rate = rate, .samples = &@as([600]i16, @splat(16384)) };

    try t.apply(.{ .create_bus = .{ .bus = 1, .parent = root_bus } });
    try t.apply(.{ .set_bus_volume = .{ .bus = 1, .volume = 0.5, .ramp_frames = 0 } });
    try t.apply(.{ .set_bus_volume = .{ .bus = root_bus, .volume = 0.5, .ramp_frames = 0 } });
    var play = testPlay(0, 0, &sound);
    play.bus = 1;
    play.volume = 0.5;
    try t.apply(.{ .play = play });
    const out = try t.render(200);
    defer testing.allocator.free(out);
    // 0.5 × 0.5 × 0.5 × 0.5, every frame, from the first.
    for (out) |sample| try testing.expectEqual(0.0625, sample);
}

test "a chain of loud buses is held at the loudest volume, however deep" {
    var graph: Graph = try .init(testing.allocator, 1, 16);
    defer graph.deinit(testing.allocator);
    var events: Events = try .init(testing.allocator, 4);
    defer events.deinit(testing.allocator);
    const sound: SoundData = .{ .channels = 2, .rate = rate, .samples = &@as([400]i16, @splat(16384)) };

    // Fifteen buses at the bound under a root at it: 1000¹⁶ is past any f32.
    try testing.expect(graph.apply(.{ .set_bus_volume = .{ .bus = root_bus, .volume = Voice.max_volume, .ramp_frames = 0 } }, &events));
    for (1..16) |bus| {
        try testing.expect(graph.apply(.{ .create_bus = .{ .bus = @intCast(bus), .parent = @intCast(bus - 1) } }, &events));
        try testing.expect(graph.apply(.{ .set_bus_volume = .{ .bus = @intCast(bus), .volume = Voice.max_volume, .ramp_frames = 0 } }, &events));
    }
    var play = testPlay(0, 0, &sound);
    play.bus = 15;
    try testing.expect(graph.apply(.{ .play = play }, &events));
    var out: [2 * 100]f32 = undefined;
    graph.render(&out, &events);
    // 0.5 × 1000: the chain at the bound, every frame.
    for (out) |sample| try testing.expectEqual(500, sample);
}

test "a muted bus silences its voices while they play on" {
    var t: TestGraph = try .init(8);
    defer t.deinit();
    const samples = countingSamples(2000);
    const sound: SoundData = .{ .channels = 1, .rate = rate, .samples = &samples };

    try t.apply(.{ .create_bus = .{ .bus = 1, .parent = root_bus } });
    var play = testPlay(0, 0, &sound);
    play.bus = 1;
    try t.apply(.{ .play = play });
    try t.apply(.{ .set_bus_muted = .{ .bus = 1, .muted = true } });
    // The first block fades to silence, so a mute is never a click: from the whole gain at its first
    // frame, straight down — half at its middle, an eighth left an eighth from its end — then nothing.
    const muted = try t.render(512);
    defer testing.allocator.free(muted);
    try testing.expectApproxEqAbs(countingAt(1) * (1 - @as(f32, 1) / block_frames), muted[2 * 1], 1e-9);
    try testing.expectApproxEqAbs(countingAt(64) * 0.5, muted[2 * 64], 1e-7);
    try testing.expectApproxEqAbs(countingAt(112) * 0.125, muted[2 * 112], 1e-7);
    for (muted[2 * block_frames ..]) |sample| try testing.expectEqual(0, sample);

    // Unmuted, it is where it would have been unmuted all along: the next block starts silent, where
    // the last ended, and rises back in from frame 512 — half at its middle, whole after it.
    try t.apply(.{ .set_bus_muted = .{ .bus = 1, .muted = false } });
    const unmuted = try t.render(2 * block_frames);
    defer testing.allocator.free(unmuted);
    try testing.expectEqual(0, unmuted[0]);
    try testing.expectApproxEqAbs(countingAt(512 + 64) * 0.5, unmuted[2 * 64], 1e-7);
    try testing.expectEqual(countingAt(512 + block_frames), unmuted[2 * block_frames]);
}

test "a bus's volume set over a ramp moves its voices a block at a time and lands on its target" {
    var t: TestGraph = try .init(8);
    defer t.deinit();
    const sound: SoundData = .{ .channels = 2, .rate = rate, .samples = &@as([2000]i16, @splat(16384)) };

    try t.apply(.{ .create_bus = .{ .bus = 1, .parent = root_bus } });
    var play = testPlay(0, 0, &sound);
    play.bus = 1;
    try t.apply(.{ .play = play });
    // From 1 to 0 over two blocks: a half at the first's end, nothing at the second's.
    try t.apply(.{ .set_bus_volume = .{ .bus = 1, .volume = 0, .ramp_frames = 2 * block_frames } });
    const out = try t.render(3 * block_frames);
    defer testing.allocator.free(out);
    // 0.5 × the gain: whole at the start, 0.75 halfway through the first block, 0.5 where the second
    // starts, 0.25 halfway through it, then silence.
    try testing.expectEqual(0.5, out[0]);
    try testing.expectEqual(0.375, out[2 * 64]);
    try testing.expectEqual(0.25, out[2 * block_frames]);
    try testing.expectEqual(0.125, out[2 * (block_frames + 64)]);
    for (out[2 * 2 * block_frames ..]) |sample| try testing.expectEqual(0, sample);
}

test "a paused bus or voice holds the voice where it was" {
    var t: TestGraph = try .init(8);
    defer t.deinit();
    const samples = countingSamples(2000);
    const sound: SoundData = .{ .channels = 1, .rate = rate, .samples = &samples };

    try t.apply(.{ .create_bus = .{ .bus = 1, .parent = root_bus } });
    var play = testPlay(0, 0, &sound);
    play.bus = 1;
    play.paused = true;
    try t.apply(.{ .play = play });
    // Made paused: silent, at its first frame.
    const waiting = try t.render(100);
    defer testing.allocator.free(waiting);
    for (waiting) |sample| try testing.expectEqual(0, sample);

    try t.apply(.{ .set_paused = .{ .voice = play.voice, .paused = false } });
    const first = try t.render(100);
    defer testing.allocator.free(first);
    try testing.expectEqual(countingAt(0), first[0]);
    try testing.expectEqual(countingAt(99), first[2 * 99]);

    try t.apply(.{ .set_bus_paused = .{ .bus = 1, .paused = true } });
    const held = try t.render(300);
    defer testing.allocator.free(held);
    for (held) |sample| try testing.expectEqual(0, sample);

    try t.apply(.{ .set_bus_paused = .{ .bus = 1, .paused = false } });
    const resumed = try t.render(1);
    defer testing.allocator.free(resumed);
    try testing.expectEqual(countingAt(100), resumed[0]);
}

test "a fade-in rises from silence and lands on the voice's volume exactly" {
    var t: TestGraph = try .init(8);
    defer t.deinit();
    const sound: SoundData = .{ .channels = 2, .rate = rate, .samples = &@as([800]i16, @splat(16384)) };

    var play = testPlay(0, 0, &sound);
    play.fade_in_frames = 200;
    try t.apply(.{ .play = play });
    const out = try t.render(300);
    defer testing.allocator.free(out);
    try testing.expectEqual(0, out[0]);
    // Halfway, half: 0.5 × 100 / 200.
    try testing.expectApproxEqAbs(0.25, out[2 * 100], 1e-6);
    try testing.expect(out[2 * 199] < 0.5);
    for (out[2 * 200 ..]) |sample| try testing.expectEqual(0.5, sample);
}

test "a volume set over a ramp lands on its target exactly" {
    var t: TestGraph = try .init(8);
    defer t.deinit();
    const sound: SoundData = .{ .channels = 2, .rate = rate, .samples = &@as([800]i16, @splat(16384)) };

    const play = testPlay(0, 0, &sound);
    try t.apply(.{ .play = play });
    try t.apply(.{ .set_volume = .{ .voice = play.voice, .volume = 0.3, .ramp_frames = 150 } });
    const out = try t.render(300);
    defer testing.allocator.free(out);
    try testing.expectEqual(0.5, out[0]);
    try testing.expect(out[2 * 149] > 0.15);
    for (out[2 * 150 ..]) |sample| try testing.expectEqual(0.5 * @as(f32, 0.3), sample);
}

test "a stop's fade ends the voice where it reaches silence" {
    var t: TestGraph = try .init(8);
    defer t.deinit();
    const sound: SoundData = .{ .channels = 2, .rate = rate, .samples = &@as([2000]i16, @splat(16384)) };

    const play = testPlay(2, 0, &sound);
    try t.apply(.{ .play = play });
    const before = try t.render(50);
    defer testing.allocator.free(before);
    try t.apply(.{ .stop = .{ .voice = play.voice, .fade_frames = 64 } });
    const out = try t.render(200);
    defer testing.allocator.free(out);
    try testing.expectEqual(0.5, out[0]);
    try testing.expectApproxEqAbs(0.25, out[2 * 32], 1e-6);
    for (out[2 * 64 ..]) |sample| try testing.expectEqual(0, sample);
    try testing.expectEqual(Event{ .voice_ended = play.voice }, t.events.pop().?);
}

test "a voice stopped with a fade while it is paused, or its bus is, ends" {
    var t: TestGraph = try .init(8);
    defer t.deinit();
    const sound: SoundData = .{ .channels = 2, .rate = rate, .samples = &@as([2000]i16, @splat(16384)) };

    var paused = testPlay(0, 0, &sound);
    paused.paused = true;
    try t.apply(.{ .play = paused });
    try t.apply(.{ .create_bus = .{ .bus = 1, .parent = root_bus } });
    try t.apply(.{ .set_bus_paused = .{ .bus = 1, .paused = true } });
    var under_paused = testPlay(1, 0, &sound);
    under_paused.bus = 1;
    try t.apply(.{ .play = under_paused });

    try t.apply(.{ .stop = .{ .voice = paused.voice, .fade_frames = 64 } });
    try t.apply(.{ .stop = .{ .voice = under_paused.voice, .fade_frames = 64 } });
    const out = try t.render(10);
    defer testing.allocator.free(out);
    for (out) |sample| try testing.expectEqual(0, sample);
    try testing.expectEqual(Event{ .voice_ended = paused.voice }, t.events.pop().?);
    try testing.expectEqual(Event{ .voice_ended = under_paused.voice }, t.events.pop().?);
}

test "a stop with no fade ends the voice at once" {
    var t: TestGraph = try .init(8);
    defer t.deinit();
    const sound: SoundData = .{ .channels = 2, .rate = rate, .samples = &@as([2000]i16, @splat(16384)) };

    const play = testPlay(0, 0, &sound);
    try t.apply(.{ .play = play });
    try t.apply(.{ .stop = .{ .voice = play.voice, .fade_frames = 0 } });
    try testing.expectEqual(Event{ .voice_ended = play.voice }, t.events.pop().?);
    const out = try t.render(10);
    defer testing.allocator.free(out);
    for (out) |sample| try testing.expectEqual(0, sample);
}

test "a looping voice wraps from its last frame to its first at the sample" {
    var t: TestGraph = try .init(8);
    defer t.deinit();
    const samples = countingSamples(5);
    const sound: SoundData = .{ .channels = 1, .rate = rate, .samples = &samples };

    var play = testPlay(0, 0, &sound);
    play.looping = true;
    try t.apply(.{ .play = play });
    const out = try t.render(300);
    defer testing.allocator.free(out);
    for (0..300) |i| try testing.expectEqual(countingAt(i % 5), out[2 * i]);

    // Two frames a step: from frame 4 to frame 1, carrying the step past the end round.
    try t.apply(.{ .stop = .{ .voice = play.voice, .fade_frames = 0 } });
    play.voice = .{ .index = 1, .generation = 0 };
    play.pitch = 2;
    try t.apply(.{ .play = play });
    const faster = try t.render(30);
    defer testing.allocator.free(faster);
    for (0..30) |i| try testing.expectEqual(countingAt(2 * i % 5), faster[2 * i]);
    try testing.expectEqual(Event{ .voice_ended = .{ .index = 0, .generation = 0 } }, t.events.pop().?);
    try testing.expectEqual(null, t.events.pop());
}

test "a voice at pitch 2 reads its sound twice as fast and ends in half the frames" {
    var t: TestGraph = try .init(8);
    defer t.deinit();
    const samples = countingSamples(100);
    const sound: SoundData = .{ .channels = 1, .rate = rate, .samples = &samples };

    var play = testPlay(0, 0, &sound);
    play.pitch = 2;
    try t.apply(.{ .play = play });
    const out = try t.render(80);
    defer testing.allocator.free(out);
    for (0..50) |i| try testing.expectEqual(countingAt(2 * i), out[2 * i]);
    for (out[2 * 50 ..]) |sample| try testing.expectEqual(0, sample);
    try testing.expectEqual(Event{ .voice_ended = play.voice }, t.events.pop().?);
}

test "a sound at half the mixer's rate lasts twice its frames" {
    var t: TestGraph = try .init(8);
    defer t.deinit();
    const samples = countingSamples(100);
    const sound: SoundData = .{ .channels = 1, .rate = rate / 2, .samples = &samples };

    try t.apply(.{ .play = testPlay(0, 0, &sound) });
    const out = try t.render(250);
    defer testing.allocator.free(out);
    // Every other mixer frame is one of the sound's own; between, a point on the curve through them.
    for (0..100) |i| try testing.expectEqual(countingAt(i), out[4 * i]);
    try testing.expectApproxEqAbs(countingAt(10) + (countingAt(11) - countingAt(10)) / 2, out[2 * 21], 1e-6);
    try testing.expect(out[2 * 199] != 0);
    for (out[2 * 200 ..]) |sample| try testing.expectEqual(0, sample);
}

test "a pitch set on a playing voice steps through its sound at its own rate" {
    var t: TestGraph = try .init(8);
    defer t.deinit();
    const samples = countingSamples(100);
    // At half the mixer's rate, pitch 1 is half a frame a step.
    const sound: SoundData = .{ .channels = 1, .rate = rate / 2, .samples = &samples };

    const play = testPlay(0, 0, &sound);
    try t.apply(.{ .play = play });
    const before = try t.render(10);
    defer testing.allocator.free(before);
    try testing.expectEqual(countingAt(4), before[2 * 8]);

    // Pitch 2 at half the rate is a frame a step from where it got to, frame 5: never two, as a step
    // of the pitch alone would be.
    try t.apply(.{ .set_pitch = .{ .voice = play.voice, .pitch = 2 } });
    const after = try t.render(10);
    defer testing.allocator.free(after);
    for (0..10) |i| try testing.expectEqual(countingAt(5 + i), after[2 * i]);
}

test "a pan set on a playing voice moves it over a block to where it is set" {
    var t: TestGraph = try .init(8);
    defer t.deinit();
    const sound: SoundData = .{ .channels = 1, .rate = rate, .samples = &@as([2000]i16, @splat(16384)) };

    const play = testPlay(0, 0, &sound);
    try t.apply(.{ .play = play });
    try t.apply(.{ .set_pan = .{ .voice = play.voice, .pan = 1 } });
    const out = try t.render(2 * block_frames);
    defer testing.allocator.free(out);
    // From the middle, √½ each side, to the right alone: nothing left, the whole of 0.5 right.
    try testing.expectApproxEqAbs(0.5 * @sqrt(0.5), out[0], 1e-6);
    try testing.expectApproxEqAbs(0.5 * @sqrt(0.5), out[1], 1e-6);
    try testing.expectApproxEqAbs(0, out[2 * block_frames], 1e-6);
    try testing.expectApproxEqAbs(0.5, out[2 * block_frames + 1], 1e-6);
}

test "a command naming a voice's old generation is dropped" {
    var t: TestGraph = try .init(8);
    defer t.deinit();
    const sound: SoundData = .{ .channels = 2, .rate = rate, .samples = &@as([20]i16, @splat(16384)) };
    const long: SoundData = .{ .channels = 2, .rate = rate, .samples = &@as([2000]i16, @splat(16384)) };

    try t.apply(.{ .play = testPlay(0, 0, &sound) });
    const first = try t.render(20);
    defer testing.allocator.free(first);
    try testing.expectEqual(Event{ .voice_ended = .{ .index = 0, .generation = 0 } }, t.events.pop().?);

    // The slot played again, at the next generation: a stop for the first misses it.
    try t.apply(.{ .play = testPlay(0, 1, &long) });
    try t.apply(.{ .stop = .{ .voice = .{ .index = 0, .generation = 0 }, .fade_frames = 0 } });
    try t.apply(.{ .set_volume = .{ .voice = .{ .index = 0, .generation = 0 }, .volume = 0, .ramp_frames = 0 } });
    const second = try t.render(20);
    defer testing.allocator.free(second);
    for (second) |sample| try testing.expectEqual(0.5, sample);
    try testing.expectEqual(null, t.events.pop());
}

test "a voice that ends while the event ring is full is reported once it has room" {
    var t: TestGraph = try .init(1);
    defer t.deinit();
    const sound: SoundData = .{ .channels = 2, .rate = rate, .samples = &@as([20]i16, @splat(16384)) };

    try t.apply(.{ .play = testPlay(0, 0, &sound) });
    try t.apply(.{ .play = testPlay(1, 0, &sound) });
    const out = try t.render(20);
    defer testing.allocator.free(out);
    try testing.expectEqual(Event{ .voice_ended = .{ .index = 0, .generation = 0 } }, t.events.pop().?);
    try testing.expectEqual(null, t.events.pop());

    const next = try t.render(1);
    defer testing.allocator.free(next);
    try testing.expectEqual(Event{ .voice_ended = .{ .index = 1, .generation = 0 } }, t.events.pop().?);
}

test "a released sound stops its voices and is handed back after them" {
    var t: TestGraph = try .init(4);
    defer t.deinit();
    const sound: SoundData = .{ .channels = 2, .rate = rate, .samples = &@as([2000]i16, @splat(16384)) };
    const other: SoundData = .{ .channels = 2, .rate = rate, .samples = &@as([2000]i16, @splat(8192)) };

    try t.apply(.{ .play = testPlay(0, 0, &sound) });
    try t.apply(.{ .play = testPlay(1, 0, &other) });
    try t.apply(.{ .release_sound = &sound });
    try testing.expectEqual(Event{ .voice_ended = .{ .index = 0, .generation = 0 } }, t.events.pop().?);
    try testing.expectEqual(Event{ .sound_released = &sound }, t.events.pop().?);
    const out = try t.render(10);
    defer testing.allocator.free(out);
    for (out) |sample| try testing.expectEqual(0.25, sample);
}

test "a sound is not released while there is no room to say so" {
    var t: TestGraph = try .init(1);
    defer t.deinit();
    const sound: SoundData = .{ .channels = 2, .rate = rate, .samples = &@as([2000]i16, @splat(16384)) };

    try testing.expect(t.events.push(.{ .voice_ended = .{ .index = 7, .generation = 0 } }));
    try t.apply(.{ .play = testPlay(0, 0, &sound) });
    try testing.expect(!t.graph.apply(.{ .release_sound = &sound }, &t.events));
    // Nothing done: the voice plays on.
    const out = try t.render(10);
    defer testing.allocator.free(out);
    for (out) |sample| try testing.expectEqual(0.5, sample);
}

test "a sound is not released while there is room for its release but not its voices' ends" {
    var t: TestGraph = try .init(2);
    defer t.deinit();
    const sound: SoundData = .{ .channels = 2, .rate = rate, .samples = &@as([2000]i16, @splat(16384)) };

    // One free slot: the release would fit, the end of the voice playing it before it would not.
    try testing.expect(t.events.push(.{ .voice_ended = .{ .index = 7, .generation = 0 } }));
    try t.apply(.{ .play = testPlay(0, 0, &sound) });
    try testing.expect(!t.graph.apply(.{ .release_sound = &sound }, &t.events));
    try testing.expectEqual(1, t.events.freeCount());

    // Collected, there is room for both: the voice's end first, then the release.
    _ = t.events.pop();
    try t.apply(.{ .release_sound = &sound });
    try testing.expectEqual(Event{ .voice_ended = .{ .index = 0, .generation = 0 } }, t.events.pop().?);
    try testing.expectEqual(Event{ .sound_released = &sound }, t.events.pop().?);
}

test "destroying a bus ends the voices playing into it" {
    var t: TestGraph = try .init(4);
    defer t.deinit();
    const sound: SoundData = .{ .channels = 2, .rate = rate, .samples = &@as([2000]i16, @splat(16384)) };

    try t.apply(.{ .create_bus = .{ .bus = 2, .parent = root_bus } });
    var on_bus = testPlay(0, 0, &sound);
    on_bus.bus = 2;
    try t.apply(.{ .play = on_bus });
    try t.apply(.{ .play = testPlay(1, 0, &sound) });
    try t.apply(.{ .destroy_bus = 2 });
    try testing.expectEqual(Event{ .voice_ended = on_bus.voice }, t.events.pop().?);
    try testing.expectEqual(null, t.events.pop());
}

test "a render of any length is the same frames as one in whole blocks" {
    const samples = countingSamples(4000);
    const sound: SoundData = .{ .channels = 1, .rate = rate, .samples = &samples };
    var whole: TestGraph = try .init(4);
    defer whole.deinit();
    var pieces: TestGraph = try .init(4);
    defer pieces.deinit();
    var play = testPlay(0, 0, &sound);
    play.fade_in_frames = 300;
    play.pitch = 0.75;
    try whole.apply(.{ .play = play });
    try pieces.apply(.{ .play = play });
    // A bus's volume and a pan changed inside the block from frame 384, between pieces: heard from the
    // block after it, as if changed where that block starts — and moving frame by frame through it
    // across the pieces that mix it.
    const louder: Command = .{ .set_bus_volume = .{ .bus = root_bus, .volume = 0.5, .ramp_frames = 200 } };
    const panned: Command = .{ .set_pan = .{ .voice = play.voice, .pan = 0.6 } };

    const first = try whole.render(512);
    defer testing.allocator.free(first);
    try whole.apply(louder);
    try whole.apply(panned);
    const second = try whole.render(488);
    defer testing.allocator.free(second);
    var got: [2000]f32 = undefined;
    var at: usize = 0;
    for ([_]usize{ 7, 128, 300, 1, 64, 500 }) |frames| {
        if (at == 435) try pieces.apply(louder);
        if (at == 500) try pieces.apply(panned);
        pieces.graph.render(got[2 * at .. 2 * (at + frames)], &pieces.events);
        at += frames;
    }
    try testing.expectEqualSlices(f32, first, got[0 .. 2 * 512]);
    try testing.expectEqualSlices(f32, second, got[2 * 512 ..]);
    // And not because nothing changed: the pan moves the voice right.
    try testing.expect(got[2 * 999 + 1] > got[2 * 999]);
}

test "a placed voice is heard by the listener of the nearest bus above it that has one" {
    var t: TestGraph = try .init(8);
    defer t.deinit();
    const sound: SoundData = .{ .channels = 1, .rate = rate, .samples = &@as([2000]i16, @splat(16384)) };

    // Bus 1 has a listener of its own, turned half round; bus 2, under it, has none; bus 3, under the
    // root, has none either.
    try t.apply(.{ .create_bus = .{ .bus = 1, .parent = root_bus } });
    try t.apply(.{ .create_bus = .{ .bus = 2, .parent = 1 } });
    try t.apply(.{ .create_bus = .{ .bus = 3, .parent = root_bus } });
    try t.apply(.{ .set_listener = .{ .bus = 1, .listener = .{
        .position = .{ .x = 0, .y = 0, .z = 0 },
        .rotation = .fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, std.math.pi),
    } } });
    var play = testPlay(0, 0, &sound);
    play.bus = 2;
    play.placement = .{ .x = 4, .y = 0, .z = 0 };
    try t.apply(.{ .play = play });
    const turned = try t.render(10);
    defer testing.allocator.free(turned);
    // On the turned listener's left, at a quarter of its volume: 0.5 × 1/4.
    try testing.expectApproxEqAbs(0.125, turned[0], 1e-6);
    try testing.expectApproxEqAbs(0, turned[1], 1e-6);

    try t.apply(.{ .stop = .{ .voice = play.voice, .fade_frames = 0 } });
    play.voice = .{ .index = 1, .generation = 0 };
    play.bus = 3;
    try t.apply(.{ .play = play });
    const root = try t.render(10);
    defer testing.allocator.free(root);
    try testing.expectApproxEqAbs(0, root[0], 1e-6);
    try testing.expectApproxEqAbs(0.125, root[1], 1e-6);
}

test "a placed stereo sound is mixed to mono, and moved by its position" {
    var t: TestGraph = try .init(8);
    defer t.deinit();
    // Left 0.5, right silent: from one point, 0.25 in each ear before its pan.
    var samples: [4000]i16 = undefined;
    for (0..2000) |i| {
        samples[2 * i] = 16384;
        samples[2 * i + 1] = 0;
    }
    const sound: SoundData = .{ .channels = 2, .rate = rate, .samples = &samples };

    var play = testPlay(0, 0, &sound);
    play.placement = .{ .x = 0, .y = 0, .z = 1 };
    try t.apply(.{ .play = play });
    const ahead = try t.render(10);
    defer testing.allocator.free(ahead);
    try testing.expectApproxEqAbs(0.25 * @sqrt(0.5), ahead[0], 1e-6);
    try testing.expectApproxEqAbs(0.25 * @sqrt(0.5), ahead[1], 1e-6);

    // Moved to the right at twice the near distance: the rest of the block it was moved in where it
    // was, a block moving there, then half as loud, right.
    try t.apply(.{ .set_position = .{ .voice = play.voice, .position = .{ .x = 2, .y = 0, .z = 0 } } });
    const moved = try t.render(2 * block_frames);
    defer testing.allocator.free(moved);
    const rest = block_frames - 10;
    try testing.expectApproxEqAbs(0.25 * @sqrt(0.5), moved[2 * (rest - 1)], 1e-6);
    try testing.expectApproxEqAbs(0, moved[2 * (rest + block_frames)], 1e-6);
    try testing.expectApproxEqAbs(0.125, moved[2 * (rest + block_frames) + 1], 1e-6);
}

test "an unplaced voice given a position is placed from then on" {
    var t: TestGraph = try .init(8);
    defer t.deinit();
    const sound: SoundData = .{ .channels = 1, .rate = rate, .samples = &@as([2000]i16, @splat(16384)) };

    const play = testPlay(0, 0, &sound);
    try t.apply(.{ .play = play });
    try t.apply(.{ .set_position = .{ .voice = play.voice, .position = .{ .x = -3, .y = 0, .z = 0 } } });
    const out = try t.render(2 * block_frames);
    defer testing.allocator.free(out);
    try testing.expectApproxEqAbs(0.5 / 3.0, out[2 * block_frames], 1e-6);
    try testing.expectApproxEqAbs(0, out[2 * block_frames + 1], 1e-6);
}

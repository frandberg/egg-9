//! The mixer: `core.Audio` on the app's thread, rendered on the platform's audio thread.
//!
//! **Two threads, each its own half.** The app's thread calls `audio()`'s entries and `pump`; the
//! output calls `render` from its audio thread. Calls queue commands for `render` to take at the start
//! of its next call, and `render` reports back what ended, which `pump` collects — once a frame, as a host
//! finishes its loads. Neither thread waits for the other.
//!
//! **Kept where it is made**: `audio()` and the output hold its address, so a mixer is not moved once
//! either is handed out.

const std = @import("std");
const math = @import("math");
const utils = @import("utils");
const core = @import("core");
const command = @import("command.zig");
const Graph = @import("Graph.zig");
const Ring = @import("ring.zig").Ring;
const SoundData = @import("SoundData.zig");

const Audio = core.Audio;
const Sound = Audio.Sound;
const Voice = Audio.Voice;
const Bus = Audio.Bus;
const Command = command.Command;
const Event = command.Event;
const BusIndex = command.BusIndex;

const log = std.log.scoped(.mixer);

const Mixer = @This();

/// What `render` writes, in frames per second: the output converts it to the device's.
pub const rate = Graph.rate;
/// Left and right, interleaved in what `render` writes.
pub const channels = Graph.channels;

/// How much a mixer holds, all of it allocated when it is made.
pub const Options = struct {
    /// The most voices playing at once; one more is `error.VoiceCapacityExceeded`.
    max_voices: u32 = 128,
    /// The most buses, the root among them; one more is `error.BusCapacityExceeded`.
    max_buses: BusIndex = 64,
    /// The most calls queued between two of the audio thread's blocks, rounded up to a power of two;
    /// one more is `error.CommandQueueFull`. A block is a few milliseconds, so this is a frame's calls
    /// several times over.
    command_capacity: u32 = 1024,
};

allocator: std.mem.Allocator,
/// The audio thread's; the app's thread touches it only before `render` is first called and after it
/// is last.
graph: Graph,
/// The app's thread to the audio thread.
commands: Ring(Command),
/// The audio thread to the app's thread.
events: Ring(Event),
/// The voices as the app's thread knows them: a slot each, freed when the audio thread reports its
/// end, so a handle is minted at `play` and never reaches a voice played later into its slot.
voices: utils.SlotMap(.voice, VoiceEntry),
max_voices: u32,
/// The buses as the app's thread knows them, by slot — the same slots the graph's are in.
buses: []BusEntry,
/// Which buses a `destroyBus` takes, by slot: room for it made once, here.
doomed: []bool,
/// The sounds by handle, each waiting for its last voice before it is freed once destroyed.
sounds: std.AutoHashMapUnmanaged(u32, *SoundData) = .empty,
/// The bus the mixer was made with, in slot 0: the root of `audio()`.
root: Bus.Handle,
/// The thread every call is made on, checked in a debug build.
owner: std.Thread.Id,
/// Whether `pump` has warned that the audio thread had to wait for it, which it does once.
warned_of_waits: bool = false,

const VoiceEntry = struct {
    sound: Sound.Handle,
    bus: BusIndex,
    /// Stopped by a call — `stop`, or a destroy above it — though the audio thread may still be fading
    /// it out.
    stopped: bool = false,
};

const BusEntry = struct {
    /// `null` for a free slot.
    handle: ?Bus.Handle = null,
    parent: BusIndex = Graph.root_bus,
};

/// A mixer holding `options`' voices, buses and queues, its root bus made, on the calling thread —
/// the thread every call is to be made on.
pub fn init(allocator: std.mem.Allocator, options: Options) std.mem.Allocator.Error!Mixer {
    std.debug.assert(options.max_buses >= 1);
    var graph: Graph = try .init(allocator, options.max_voices, options.max_buses);
    errdefer graph.deinit(allocator);
    var commands: Ring(Command) = try .init(allocator, options.command_capacity);
    errdefer commands.deinit(allocator);
    // An end waits for room rather than being dropped (`Graph.end`), and a release for room for its
    // voices' ends and itself (`Graph.apply`), so any size past the voices works; this one holds every
    // voice ending in one block, and the releases behind them.
    var events: Ring(Event) = try .init(allocator, @as(usize, options.max_voices) + 64);
    errdefer events.deinit(allocator);
    const buses = try allocator.alloc(BusEntry, options.max_buses);
    errdefer allocator.free(buses);
    @memset(buses, .{});
    const doomed = try allocator.alloc(bool, options.max_buses);
    const root = Bus.Handle.next();
    buses[Graph.root_bus] = .{ .handle = root };
    return .{
        .allocator = allocator,
        .graph = graph,
        .commands = commands,
        .events = events,
        .voices = .init(allocator),
        .max_voices = options.max_voices,
        .buses = buses,
        .doomed = doomed,
        .root = root,
        .owner = std.Thread.getCurrentId(),
    };
}

/// Free everything, the sounds still waiting for the audio thread included. The output must have
/// stopped calling `render`.
pub fn deinit(self: *Mixer) void {
    // A destroyed sound is in the command queue or, released, in the event queue, never both.
    while (self.commands.pop()) |cmd| switch (cmd) {
        .release_sound => |sound| self.freeSound(sound),
        else => {},
    };
    while (self.events.pop()) |event| switch (event) {
        .sound_released => |sound| self.freeSound(sound),
        .voice_ended => {},
    };
    var sounds = self.sounds.valueIterator();
    while (sounds.next()) |sound| self.freeSound(sound.*);
    self.sounds.deinit(self.allocator);
    self.voices.deinit();
    self.allocator.free(self.buses);
    self.allocator.free(self.doomed);
    self.events.deinit(self.allocator);
    self.commands.deinit(self.allocator);
    self.graph.deinit(self.allocator);
}

/// The mixer as `core.Audio`, rooted at its root bus.
pub fn audio(self: *Mixer) Audio {
    return .{ .ctx = self, .vtab = &vtab, .root = self.root };
}

/// Mix the next `out.len / channels` frames into `out`, interleaved left and right at `rate`,
/// overwriting it: what an output calls from its audio thread. Takes the calls queued since the last
/// block first. Any length; never allocates, locks or waits.
pub fn render(self: *Mixer, out: []f32) void {
    while (self.commands.peek()) |cmd| {
        if (!self.graph.apply(cmd.*, &self.events)) break;
        _ = self.commands.pop();
    }
    self.graph.render(out, &self.events);
}

/// Collect what the audio thread reported: free the slots of voices that ended and the frames of
/// sounds no voice plays any longer. Once a frame, on the app's thread.
pub fn pump(self: *Mixer) void {
    self.checkThread();
    while (self.events.pop()) |event| switch (event) {
        .voice_ended => |handle| _ = self.voices.take(handle) catch unreachable,
        .sound_released => |sound| self.freeSound(sound),
    };
    if (!self.warned_of_waits) {
        const waits = self.graph.waits.load(.monotonic);
        if (waits > 0) {
            self.warned_of_waits = true;
            log.warn("the audio thread waited {d} times for its events to be collected: pump is called less often than the audio thread fills its {d} events", .{ waits, self.events.items.len });
        }
    }
}

fn freeSound(self: *Mixer, sound: *const SoundData) void {
    self.allocator.free(sound.samples);
    self.allocator.destroy(sound);
}

fn checkThread(self: *const Mixer) void {
    std.debug.assert(std.Thread.getCurrentId() == self.owner);
}

/// `cmd` queued; the caller has made sure there is room.
fn send(self: *Mixer, cmd: Command) void {
    std.debug.assert(self.commands.push(cmd));
}

fn requireRoom(self: *const Mixer, count: usize) error{CommandQueueFull}!void {
    if (self.commands.freeCount() < count) return error.CommandQueueFull;
}

fn findBus(self: *const Mixer, handle: Bus.Handle) error{BusNotFound}!BusIndex {
    for (self.buses, 0..) |bus, index| {
        if (bus.handle) |live| if (live.eql(handle)) return @intCast(index);
    }
    return error.BusNotFound;
}

/// A duration in the mixer's frames, to the nearest; none for zero or less.
fn framesOf(duration: std.Io.Duration) u32 {
    if (duration.nanoseconds <= 0) return 0;
    const frames = @divTrunc(duration.nanoseconds * rate + std.time.ns_per_s / 2, std.time.ns_per_s);
    return std.math.cast(u32, frames) orelse std.math.maxInt(u32);
}

fn checkVolume(volume: f32) error{VolumeOutOfRange}!void {
    if (!(volume >= 0 and volume <= Voice.max_volume)) return error.VolumeOutOfRange;
}

fn checkPitch(pitch: f32) error{PitchOutOfRange}!void {
    if (!(pitch >= Voice.min_pitch and pitch <= Voice.max_pitch)) return error.PitchOutOfRange;
}

fn checkPan(pan: f32) error{PanOutOfRange}!void {
    if (!(pan >= -1 and pan <= 1)) return error.PanOutOfRange;
}

fn isFinitePoint(point: math.Vec3f) bool {
    return std.math.isFinite(point.x) and std.math.isFinite(point.y) and std.math.isFinite(point.z);
}

fn fromContext(ctx: *anyopaque) *Mixer {
    return @ptrCast(@alignCast(ctx));
}

const vtab = core.boundary.implement(Audio.VTab, .{
    .createSound = &createSound,
    .destroySound = &destroySound,
    .play = &play,
    .stop = &stop,
    .setPaused = &setPaused,
    .setVolume = &setVolume,
    .setPitch = &setPitch,
    .setPan = &setPan,
    .isPlaying = &isPlaying,
    .setPositions = &setPositions,
    .createBus = &createBus,
    .destroyBus = &destroyBus,
    .setBusVolume = &setBusVolume,
    .setBusMuted = &setBusMuted,
    .setBusPaused = &setBusPaused,
    .setListener = &setListener,
});

fn createSound(ctx: *anyopaque, desc: Sound.Desc) !Sound.Handle {
    const self = fromContext(ctx);
    self.checkThread();
    if (desc.channels != 1 and desc.channels != 2) return error.SoundChannelsUnsupported;
    if (desc.rate < Sound.min_rate or desc.rate > Sound.max_rate) return error.SoundRateOutOfRange;
    if (desc.samples.len == 0) return error.SoundEmpty;
    if (desc.samples.len % desc.channels != 0) return error.SoundLengthMismatch;

    try self.sounds.ensureUnusedCapacity(self.allocator, 1);
    const samples = try self.allocator.dupe(i16, desc.samples);
    errdefer self.allocator.free(samples);
    const sound = try self.allocator.create(SoundData);
    sound.* = .{ .channels = desc.channels, .rate = desc.rate, .samples = samples };
    const handle = Sound.Handle.next();
    self.sounds.putAssumeCapacity(handle.value, sound);
    return handle;
}

fn destroySound(ctx: *anyopaque, handle: Sound.Handle) !void {
    const self = fromContext(ctx);
    self.checkThread();
    const sound = self.sounds.get(handle.value) orelse return error.SoundNotFound;
    try self.requireRoom(1);
    self.send(.{ .release_sound = sound });
    _ = self.sounds.remove(handle.value);
    var voices = self.voices.iterator();
    while (voices.next()) |entry| {
        if (entry.value.sound.eql(handle)) entry.value.stopped = true;
    }
}

fn play(ctx: *anyopaque, root: Bus.Handle, desc: Voice.Desc) !Voice.Handle {
    const self = fromContext(ctx);
    self.checkThread();
    const sound = self.sounds.get(desc.sound.value) orelse return error.SoundNotFound;
    const bus = try self.findBus(desc.bus orelse root);
    try checkVolume(desc.volume);
    try checkPitch(desc.pitch);
    try checkPan(desc.pan);
    if (!(desc.spatial.min_distance > 0) or !(desc.spatial.max_distance >= desc.spatial.min_distance) or !std.math.isFinite(desc.spatial.max_distance))
        return error.SpatialRangeInvalid;
    const placement: ?math.Vec3f = switch (desc.placement) {
        .none => null,
        .at => |position| if (isFinitePoint(position)) position else return error.PositionInvalid,
    };
    if (self.voices.count() >= self.max_voices) return error.VoiceCapacityExceeded;
    try self.requireRoom(1);

    const handle = try self.voices.create(.{ .sound = desc.sound, .bus = bus });
    self.send(.{ .play = .{
        .voice = handle,
        .sound = sound,
        .bus = bus,
        .volume = desc.volume,
        .pitch = desc.pitch,
        .looping = desc.looping,
        .paused = desc.start_paused,
        .fade_in_frames = framesOf(desc.fade_in),
        .pan = desc.pan,
        .placement = placement,
        .spatial = desc.spatial,
    } });
    return handle;
}

fn stop(ctx: *anyopaque, voice: Voice.Handle, fade: std.Io.Duration) !void {
    const self = fromContext(ctx);
    self.checkThread();
    const entry = self.voices.get(voice) orelse return;
    try self.requireRoom(1);
    self.send(.{ .stop = .{ .voice = voice, .fade_frames = framesOf(fade) } });
    entry.stopped = true;
}

fn setPaused(ctx: *anyopaque, voice: Voice.Handle, paused: bool) !void {
    const self = fromContext(ctx);
    self.checkThread();
    if (self.voices.get(voice) == null) return;
    try self.requireRoom(1);
    self.send(.{ .set_paused = .{ .voice = voice, .paused = paused } });
}

fn setVolume(ctx: *anyopaque, voice: Voice.Handle, volume: f32, ramp: std.Io.Duration) !void {
    const self = fromContext(ctx);
    self.checkThread();
    try checkVolume(volume);
    if (self.voices.get(voice) == null) return;
    try self.requireRoom(1);
    self.send(.{ .set_volume = .{ .voice = voice, .volume = volume, .ramp_frames = framesOf(ramp) } });
}

fn setPitch(ctx: *anyopaque, voice: Voice.Handle, pitch: f32) !void {
    const self = fromContext(ctx);
    self.checkThread();
    try checkPitch(pitch);
    if (self.voices.get(voice) == null) return;
    try self.requireRoom(1);
    self.send(.{ .set_pitch = .{ .voice = voice, .pitch = pitch } });
}

fn setPan(ctx: *anyopaque, voice: Voice.Handle, pan: f32) !void {
    const self = fromContext(ctx);
    self.checkThread();
    try checkPan(pan);
    if (self.voices.get(voice) == null) return;
    try self.requireRoom(1);
    self.send(.{ .set_pan = .{ .voice = voice, .pan = pan } });
}

fn isPlaying(ctx: *anyopaque, voice: Voice.Handle) bool {
    const self = fromContext(ctx);
    self.checkThread();
    const entry = self.voices.get(voice) orelse return false;
    return !entry.stopped;
}

fn setPositions(ctx: *anyopaque, updates: []const Voice.PositionUpdate) !void {
    const self = fromContext(ctx);
    self.checkThread();
    var live: usize = 0;
    for (updates) |update| {
        if (!isFinitePoint(update.position)) return error.PositionInvalid;
        if (self.voices.get(update.voice) != null) live += 1;
    }
    try self.requireRoom(live);
    for (updates) |update| {
        if (self.voices.get(update.voice) == null) continue;
        self.send(.{ .set_position = .{ .voice = update.voice, .position = update.position } });
    }
}

fn createBus(ctx: *anyopaque, root: Bus.Handle, desc: Bus.Desc) !Bus.Handle {
    const self = fromContext(ctx);
    self.checkThread();
    const parent = try self.findBus(desc.parent orelse root);
    const index: BusIndex = for (self.buses, 0..) |bus, index| {
        if (bus.handle == null) break @intCast(index);
    } else return error.BusCapacityExceeded;
    try self.requireRoom(1);
    const handle = Bus.Handle.next();
    self.buses[index] = .{ .handle = handle, .parent = parent };
    self.send(.{ .create_bus = .{ .bus = index, .parent = parent } });
    return handle;
}

fn destroyBus(ctx: *anyopaque, root: Bus.Handle, handle: Bus.Handle) !void {
    const self = fromContext(ctx);
    self.checkThread();
    const top = try self.findBus(handle);
    // The view's root or a bus above it: walked up from the root, which only the mixer's root ends.
    var above = try self.findBus(root);
    while (true) : (above = self.buses[above].parent) {
        if (above == top) return error.BusInvalid;
        if (above == Graph.root_bus) break;
    }

    // The bus and every bus under it, each after its parent: found by sweeping for children of what is
    // found until a sweep finds none, at most a sweep a level.
    const doomed = self.doomed;
    @memset(doomed, false);
    doomed[top] = true;
    var count: usize = 1;
    var found = true;
    while (found) {
        found = false;
        for (self.buses, 0..) |bus, index| {
            if (bus.handle == null or doomed[index] or !doomed[bus.parent]) continue;
            doomed[index] = true;
            count += 1;
            found = true;
        }
    }
    try self.requireRoom(count);
    for (self.buses, doomed, 0..) |*bus, is_doomed, index| {
        if (!is_doomed) continue;
        self.send(.{ .destroy_bus = @intCast(index) });
        bus.* = .{};
    }
    var voices = self.voices.iterator();
    while (voices.next()) |entry| {
        if (doomed[entry.value.bus]) entry.value.stopped = true;
    }
}

fn setBusVolume(ctx: *anyopaque, handle: Bus.Handle, volume: f32, ramp: std.Io.Duration) !void {
    const self = fromContext(ctx);
    self.checkThread();
    const bus = try self.findBus(handle);
    try checkVolume(volume);
    try self.requireRoom(1);
    self.send(.{ .set_bus_volume = .{ .bus = bus, .volume = volume, .ramp_frames = framesOf(ramp) } });
}

fn setBusMuted(ctx: *anyopaque, handle: Bus.Handle, muted: bool) !void {
    const self = fromContext(ctx);
    self.checkThread();
    const bus = try self.findBus(handle);
    try self.requireRoom(1);
    self.send(.{ .set_bus_muted = .{ .bus = bus, .muted = muted } });
}

fn setBusPaused(ctx: *anyopaque, handle: Bus.Handle, paused: bool) !void {
    const self = fromContext(ctx);
    self.checkThread();
    const bus = try self.findBus(handle);
    try self.requireRoom(1);
    self.send(.{ .set_bus_paused = .{ .bus = bus, .paused = paused } });
}

fn setListener(ctx: *anyopaque, root: Bus.Handle, listener: math.Transform3D) !void {
    const self = fromContext(ctx);
    self.checkThread();
    const bus = try self.findBus(root);
    const rotation = listener.rotation;
    const finite_rotation = std.math.isFinite(rotation.x) and std.math.isFinite(rotation.y) and std.math.isFinite(rotation.z) and std.math.isFinite(rotation.w);
    if (!isFinitePoint(listener.position) or !finite_rotation or !rotation.isUnit()) return error.ListenerInvalid;
    try self.requireRoom(1);
    self.send(.{ .set_listener = .{ .bus = bus, .listener = listener } });
}

const testing = std.testing;

/// The frames of a stereo sound of `frames` frames at `left` and `right` throughout.
fn steadyStereo(comptime frames: usize, left: i16, right: i16) [2 * frames]i16 {
    var samples: [2 * frames]i16 = undefined;
    for (0..frames) |i| {
        samples[2 * i] = left;
        samples[2 * i + 1] = right;
    }
    return samples;
}

/// `frames` frames rendered, in a buffer the caller frees.
fn renderFrames(mixer: *Mixer, frames: usize) ![]f32 {
    const out = try testing.allocator.alloc(f32, frames * channels);
    mixer.render(out);
    return out;
}

test "a sound played through the interface reaches render as its samples" {
    var mixer: Mixer = try .init(testing.allocator, .{});
    defer mixer.deinit();
    const audio_ = mixer.audio();
    const samples = steadyStereo(300, 16384, -8192);
    const sound = try audio_.createSound(.{ .channels = 2, .rate = rate, .samples = &samples });
    const voice = try audio_.play(.{ .sound = sound, .volume = 0.5 });
    try testing.expect(audio_.isPlaying(voice));

    const out = try renderFrames(&mixer, 200);
    defer testing.allocator.free(out);
    for (0..200) |i| {
        try testing.expectEqual(0.25, out[2 * i]);
        try testing.expectEqual(-0.125, out[2 * i + 1]);
    }
}

test "a voice's slot is played into again only once its end is collected, and its old handle misses" {
    var mixer: Mixer = try .init(testing.allocator, .{ .max_voices = 1 });
    defer mixer.deinit();
    const audio_ = mixer.audio();
    const short = steadyStereo(10, 16384, 16384);
    const long = steadyStereo(1000, 8192, 8192);
    const short_sound = try audio_.createSound(.{ .channels = 2, .rate = rate, .samples = &short });
    const long_sound = try audio_.createSound(.{ .channels = 2, .rate = rate, .samples = &long });

    const first = try audio_.play(.{ .sound = short_sound });
    const ran_out = try renderFrames(&mixer, 20);
    defer testing.allocator.free(ran_out);
    // It ran out on the audio thread, which this thread has not heard yet: still playing, its slot held.
    try testing.expect(audio_.isPlaying(first));
    try testing.expectError(error.VoiceCapacityExceeded, audio_.play(.{ .sound = long_sound }));

    mixer.pump();
    try testing.expect(!audio_.isPlaying(first));
    const second = try audio_.play(.{ .sound = long_sound });
    try testing.expectEqual(first.index, second.index);
    try testing.expect(second.generation != first.generation);

    // The first's handle reaches nothing, the second least of all.
    try audio_.setVolume(first, 0, .zero);
    try audio_.stop(first, .zero);
    try testing.expect(audio_.isPlaying(second));
    const out = try renderFrames(&mixer, 20);
    defer testing.allocator.free(out);
    for (out) |sample| try testing.expectEqual(0.25, sample);
}

test "a stopped voice is no longer playing at once, and ends after its fade" {
    var mixer: Mixer = try .init(testing.allocator, .{});
    defer mixer.deinit();
    const audio_ = mixer.audio();
    const samples = steadyStereo(4800, 16384, 16384);
    const sound = try audio_.createSound(.{ .channels = 2, .rate = rate, .samples = &samples });

    const voice = try audio_.play(.{ .sound = sound });
    // 2 ms: 96 of the mixer's frames.
    try audio_.stop(voice, .fromMilliseconds(2));
    try testing.expect(!audio_.isPlaying(voice));
    const out = try renderFrames(&mixer, 200);
    defer testing.allocator.free(out);
    try testing.expect(out[2 * 95] > 0);
    for (out[2 * 96 ..]) |sample| try testing.expectEqual(0, sample);
    mixer.pump();
    try testing.expectEqual(0, mixer.voices.count());
}

test "a paused voice stopped with a fade gives its slot back" {
    var mixer: Mixer = try .init(testing.allocator, .{ .max_voices = 1 });
    defer mixer.deinit();
    const audio_ = mixer.audio();
    const samples = steadyStereo(4800, 16384, 16384);
    const sound = try audio_.createSound(.{ .channels = 2, .rate = rate, .samples = &samples });

    const voice = try audio_.play(.{ .sound = sound, .start_paused = true });
    try audio_.stop(voice, .fromMilliseconds(100));
    const out = try renderFrames(&mixer, 10);
    defer testing.allocator.free(out);
    mixer.pump();
    try testing.expectEqual(0, mixer.voices.count());
    _ = try audio_.play(.{ .sound = sound });
}

test "a full command queue refuses a call by name and changes nothing" {
    var mixer: Mixer = try .init(testing.allocator, .{ .command_capacity = 2 });
    defer mixer.deinit();
    const audio_ = mixer.audio();
    const samples = steadyStereo(1000, 16384, 16384);
    const sound = try audio_.createSound(.{ .channels = 2, .rate = rate, .samples = &samples });

    const bus = try audio_.createBus(.{});
    const made = try renderFrames(&mixer, 1);
    defer testing.allocator.free(made);
    const a = try audio_.play(.{ .sound = sound, .placement = .{ .at = .{ .x = 0, .y = 0, .z = 0 } } });
    const b = try audio_.play(.{ .sound = sound, .placement = .{ .at = .{ .x = 0, .y = 0, .z = 0 } } });
    try testing.expectError(error.CommandQueueFull, audio_.play(.{ .sound = sound }));
    try testing.expectEqual(2, mixer.voices.count());
    try testing.expectError(error.CommandQueueFull, audio_.createBus(.{}));
    var buses: usize = 0;
    for (mixer.buses) |entry| buses += @intFromBool(entry.handle != null);
    try testing.expectEqual(2, buses);
    try testing.expectError(error.CommandQueueFull, audio_.destroySound(sound));
    try testing.expect(mixer.sounds.contains(sound.value));
    try testing.expectError(error.CommandQueueFull, audio_.stop(a, .zero));
    try testing.expect(audio_.isPlaying(a));
    try testing.expectError(error.CommandQueueFull, audio_.destroyBus(bus));
    _ = try mixer.findBus(bus);
    try testing.expect(audio_.isPlaying(a) and audio_.isPlaying(b));

    // Taken by the audio thread, the queue has room for two again — not for a batch of three, which is
    // refused whole.
    const out = try renderFrames(&mixer, 1);
    defer testing.allocator.free(out);
    const updates = [_]Voice.PositionUpdate{
        .{ .voice = a, .position = .{ .x = 1, .y = 0, .z = 0 } },
        .{ .voice = b, .position = .{ .x = 1, .y = 0, .z = 0 } },
        .{ .voice = a, .position = .{ .x = 2, .y = 0, .z = 0 } },
    };
    try testing.expectError(error.CommandQueueFull, audio_.setPositions(&updates));
    try testing.expectEqual(2, mixer.commands.freeCount());
    try audio_.setPositions(updates[0..2]);
    try testing.expectEqual(0, mixer.commands.freeCount());
}

test "a release the event ring has no room for waits at the head of the queue, holding what is behind it" {
    var mixer: Mixer = try .init(testing.allocator, .{ .max_voices = 1 });
    defer mixer.deinit();
    const audio_ = mixer.audio();
    const samples = steadyStereo(4800, 16384, 16384);
    const sound = try audio_.createSound(.{ .channels = 2, .rate = rate, .samples = &samples });
    _ = try audio_.play(.{ .sound = sound, .looping = true });
    const started = try renderFrames(&mixer, 1);
    defer testing.allocator.free(started);

    // The event ring full, as an app's thread that has not collected leaves it.
    var filled: usize = 0;
    while (mixer.events.push(.{ .voice_ended = .{ .index = 99, .generation = 0 } })) filled += 1;
    try audio_.destroySound(sound);
    try audio_.setBusVolume(audio_.master(), 0.25, .zero);

    // Refused: the voice plays on at its volume, the bus's change waits behind the release, and both
    // stay queued.
    const held = try renderFrames(&mixer, 10);
    defer testing.allocator.free(held);
    for (held) |sample| try testing.expectEqual(0.5, sample);
    try testing.expectEqual(mixer.commands.items.len - 2, mixer.commands.freeCount());

    // Collected, the next `render` takes both in order: the voice ended, the release reported after it.
    for (0..filled) |_| _ = mixer.events.pop();
    const taken = try renderFrames(&mixer, 10);
    defer testing.allocator.free(taken);
    for (taken) |sample| try testing.expectEqual(0, sample);
    try testing.expectEqual(mixer.commands.items.len, mixer.commands.freeCount());
    try testing.expectEqual(0.25, mixer.graph.buses[Graph.root_bus].volume.value);
    // The release waited, which `pump` warns of.
    const level = testing.log_level;
    testing.log_level = .err;
    defer testing.log_level = level;
    mixer.pump();
    try testing.expectEqual(0, mixer.voices.count());
}

test "a destroyed sound stops its voices and is freed only once the audio thread lets it go" {
    var failing: std.testing.FailingAllocator = .init(testing.allocator, .{});
    var mixer: Mixer = try .init(failing.allocator(), .{});
    defer mixer.deinit();
    const audio_ = mixer.audio();
    const samples = steadyStereo(1000, 16384, 16384);
    const sound = try audio_.createSound(.{ .channels = 2, .rate = rate, .samples = &samples });
    const voice = try audio_.play(.{ .sound = sound });

    const freed = failing.freed_bytes;
    try audio_.destroySound(sound);
    try testing.expect(!audio_.isPlaying(voice));
    try testing.expectError(error.SoundNotFound, audio_.play(.{ .sound = sound }));
    try testing.expectError(error.SoundNotFound, audio_.destroySound(sound));
    // Collected before the audio thread has taken the release: nothing to free yet.
    mixer.pump();
    try testing.expectEqual(freed, failing.freed_bytes);

    const out = try renderFrames(&mixer, 10);
    defer testing.allocator.free(out);
    for (out) |sample| try testing.expectEqual(0, sample);
    try testing.expectEqual(freed, failing.freed_bytes);
    mixer.pump();
    try testing.expectEqual(freed + samples.len * @sizeOf(i16) + @sizeOf(SoundData), failing.freed_bytes);
}

test "destroying a bus takes the buses and voices under it, and frees their slots" {
    var mixer: Mixer = try .init(testing.allocator, .{ .max_buses = 3 });
    defer mixer.deinit();
    const audio_ = mixer.audio();
    const samples = steadyStereo(1000, 16384, 16384);
    const sound = try audio_.createSound(.{ .channels = 2, .rate = rate, .samples = &samples });

    const top = try audio_.createBus(.{});
    const under = try audio_.createBus(.{ .parent = top });
    try testing.expectError(error.BusCapacityExceeded, audio_.createBus(.{}));
    const voice = try audio_.play(.{ .sound = sound, .bus = under });
    const beside = try audio_.play(.{ .sound = sound, .volume = 0.5 });

    try audio_.destroyBus(top);
    try testing.expect(!audio_.isPlaying(voice));
    try testing.expect(audio_.isPlaying(beside));
    try testing.expectError(error.BusNotFound, audio_.setBusVolume(under, 0.5, .zero));
    try testing.expectError(error.BusNotFound, audio_.play(.{ .sound = sound, .bus = top }));
    const out = try renderFrames(&mixer, 10);
    defer testing.allocator.free(out);
    for (out) |sample| try testing.expectEqual(0.25, sample);

    _ = try audio_.createBus(.{});
    _ = try audio_.createBus(.{});
}

test "a view makes and plays under its root, hears its own listener, and cannot destroy its root" {
    var mixer: Mixer = try .init(testing.allocator, .{});
    defer mixer.deinit();
    const host = mixer.audio();
    const mono: [2000]i16 = @splat(16384);
    const sound = try host.createSound(.{ .channels = 1, .rate = rate, .samples = &mono });

    const game_bus = try host.createBus(.{});
    const game = host.viewAt(game_bus);
    try testing.expectEqual(game_bus, game.master());
    const game_child = try game.createBus(.{});
    try testing.expectEqual(try mixer.findBus(game_bus), mixer.buses[try mixer.findBus(game_child)].parent);

    // The game turns its listener half round: its voice on the right of the world is on its left. The
    // host's beside it hears the host's listener, unturned.
    try game.setListener(.{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = .fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, std.math.pi) });
    const right: Voice.Placement = .{ .at = .{ .x = 2, .y = 0, .z = 0 } };
    const game_voice = try game.play(.{ .sound = sound, .placement = right });
    const out = try renderFrames(&mixer, 10);
    defer testing.allocator.free(out);
    try testing.expectApproxEqAbs(0.25, out[0], 1e-6);
    try testing.expectApproxEqAbs(0, out[1], 1e-6);
    try game.stop(game_voice, .zero);
    _ = try host.play(.{ .sound = sound, .placement = right });
    const host_out = try renderFrames(&mixer, 10);
    defer testing.allocator.free(host_out);
    try testing.expectApproxEqAbs(0, host_out[0], 1e-6);
    try testing.expectApproxEqAbs(0.25, host_out[1], 1e-6);

    try testing.expectError(error.BusInvalid, game.destroyBus(game.master()));
    try testing.expectError(error.BusInvalid, game.destroyBus(host.master()));
    try testing.expectError(error.BusInvalid, host.destroyBus(host.master()));
    // The host ends the game's bus, and with it what the game left playing.
    const left_playing = try game.play(.{ .sound = sound, .bus = game_child });
    try host.destroyBus(game_bus);
    try testing.expect(!game.isPlaying(left_playing));
}

test "a view cannot destroy its root or any bus above it" {
    var mixer: Mixer = try .init(testing.allocator, .{});
    defer mixer.deinit();
    const host = mixer.audio();
    const a = try host.createBus(.{});
    const b = try host.createBus(.{ .parent = a });
    const beside = try host.createBus(.{ .parent = a });
    const view = host.viewAt(b);
    const under = try view.createBus(.{});

    try testing.expectError(error.BusInvalid, view.destroyBus(b));
    try testing.expectError(error.BusInvalid, view.destroyBus(a));
    try testing.expectError(error.BusInvalid, view.destroyBus(host.master()));
    try testing.expect(mixer.buses[try mixer.findBus(b)].handle != null);
    // A bus under its root, or beside it, is not above it.
    try view.destroyBus(under);
    try view.destroyBus(beside);
    try host.destroyBus(a);
}

test "each value out of its range is refused by name" {
    var mixer: Mixer = try .init(testing.allocator, .{ .max_voices = 1 });
    defer mixer.deinit();
    const audio_ = mixer.audio();
    const stereo = steadyStereo(10, 0, 0);

    try testing.expectError(error.SoundChannelsUnsupported, audio_.createSound(.{ .channels = 3, .rate = rate, .samples = &stereo }));
    try testing.expectError(error.SoundChannelsUnsupported, audio_.createSound(.{ .channels = 0, .rate = rate, .samples = &stereo }));
    try testing.expectError(error.SoundRateOutOfRange, audio_.createSound(.{ .channels = 2, .rate = Sound.min_rate - 1, .samples = &stereo }));
    try testing.expectError(error.SoundRateOutOfRange, audio_.createSound(.{ .channels = 2, .rate = Sound.max_rate + 1, .samples = &stereo }));
    try testing.expectError(error.SoundEmpty, audio_.createSound(.{ .channels = 1, .rate = rate, .samples = &.{} }));
    try testing.expectError(error.SoundLengthMismatch, audio_.createSound(.{ .channels = 2, .rate = rate, .samples = stereo[0..5] }));
    const sound = try audio_.createSound(.{ .channels = 2, .rate = rate, .samples = &stereo });

    try testing.expectError(error.VolumeOutOfRange, audio_.play(.{ .sound = sound, .volume = -0.1 }));
    try testing.expectError(error.VolumeOutOfRange, audio_.play(.{ .sound = sound, .volume = std.math.nan(f32) }));
    try testing.expectError(error.VolumeOutOfRange, audio_.play(.{ .sound = sound, .volume = std.math.inf(f32) }));
    try testing.expectError(error.PitchOutOfRange, audio_.play(.{ .sound = sound, .pitch = 0 }));
    try testing.expectError(error.PitchOutOfRange, audio_.play(.{ .sound = sound, .pitch = Voice.max_pitch * 2 }));
    try testing.expectError(error.PanOutOfRange, audio_.play(.{ .sound = sound, .pan = 1.5 }));
    try testing.expectError(error.SpatialRangeInvalid, audio_.play(.{ .sound = sound, .spatial = .{ .min_distance = 0 } }));
    try testing.expectError(error.SpatialRangeInvalid, audio_.play(.{ .sound = sound, .spatial = .{ .min_distance = 5, .max_distance = 4 } }));
    try testing.expectError(error.SpatialRangeInvalid, audio_.play(.{ .sound = sound, .spatial = .{ .max_distance = std.math.inf(f32) } }));
    try testing.expectError(error.PositionInvalid, audio_.play(.{ .sound = sound, .placement = .{ .at = .{ .x = std.math.nan(f32), .y = 0, .z = 0 } } }));
    try testing.expectError(error.BusNotFound, audio_.play(.{ .sound = sound, .bus = Bus.Handle.next() }));
    try testing.expectError(error.SoundNotFound, audio_.play(.{ .sound = Sound.Handle.next() }));
    try testing.expectEqual(0, mixer.voices.count());

    const voice = try audio_.play(.{ .sound = sound, .looping = true });
    try testing.expectError(error.VoiceCapacityExceeded, audio_.play(.{ .sound = sound }));
    try testing.expectError(error.VolumeOutOfRange, audio_.setVolume(voice, -1, .zero));
    try testing.expectError(error.PitchOutOfRange, audio_.setPitch(voice, Voice.min_pitch / 2));
    try testing.expectError(error.PanOutOfRange, audio_.setPan(voice, -2));
    try testing.expectError(error.PositionInvalid, audio_.setPositions(&.{.{ .voice = voice, .position = .{ .x = 0, .y = std.math.inf(f32), .z = 0 } }}));
    try testing.expectError(error.VolumeOutOfRange, audio_.setBusVolume(audio_.master(), -1, .zero));
    try testing.expectError(error.BusNotFound, audio_.setBusMuted(Bus.Handle.next(), true));
    try testing.expectError(error.BusNotFound, audio_.setBusPaused(Bus.Handle.next(), true));
    try testing.expectError(error.BusNotFound, audio_.createBus(.{ .parent = Bus.Handle.next() }));
    try testing.expectError(error.BusNotFound, audio_.destroyBus(Bus.Handle.next()));
    try testing.expectError(error.ListenerInvalid, audio_.setListener(.{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = .{ .x = 1, .y = 1, .z = 0, .w = 0 } }));
    try testing.expectError(error.ListenerInvalid, audio_.setListener(.{ .position = .{ .x = std.math.nan(f32), .y = 0, .z = 0 } }));
    try testing.expectError(error.BusNotFound, audio_.viewAt(Bus.Handle.next()).setListener(.identity));
}

test "a volume is taken up to its bound and refused by name past it" {
    var mixer: Mixer = try .init(testing.allocator, .{});
    defer mixer.deinit();
    const audio_ = mixer.audio();
    const samples = steadyStereo(10, 0, 0);
    const sound = try audio_.createSound(.{ .channels = 2, .rate = rate, .samples = &samples });
    const past = std.math.nextAfter(f32, Voice.max_volume, std.math.inf(f32));

    const voice = try audio_.play(.{ .sound = sound, .volume = Voice.max_volume });
    try testing.expectError(error.VolumeOutOfRange, audio_.play(.{ .sound = sound, .volume = past }));
    try audio_.setVolume(voice, Voice.max_volume, .zero);
    try testing.expectError(error.VolumeOutOfRange, audio_.setVolume(voice, past, .zero));
    try audio_.setBusVolume(audio_.master(), Voice.max_volume, .zero);
    try testing.expectError(error.VolumeOutOfRange, audio_.setBusVolume(audio_.master(), past, .zero));
    try testing.expectEqual(1, mixer.voices.count());
}

test "a duration is the mixer's frames to the nearest" {
    try testing.expectEqual(48, framesOf(.fromMilliseconds(1)));
    try testing.expectEqual(48_000, framesOf(.fromSeconds(1)));
    // 10 µs is 0.48 of a frame, 11 µs 0.528.
    try testing.expectEqual(0, framesOf(.fromMicroseconds(10)));
    try testing.expectEqual(1, framesOf(.fromMicroseconds(11)));
    try testing.expectEqual(0, framesOf(.fromMilliseconds(-5)));
    try testing.expectEqual(std.math.maxInt(u32), framesOf(.fromSeconds(1_000_000)));
}

fn playThrough(allocator: std.mem.Allocator) !void {
    var mixer: Mixer = try .init(allocator, .{ .max_voices = 4, .max_buses = 4, .command_capacity = 16 });
    defer mixer.deinit();
    const audio_ = mixer.audio();
    const samples = steadyStereo(100, 16384, 16384);
    const sound = try audio_.createSound(.{ .channels = 2, .rate = rate, .samples = &samples });
    const kept = try audio_.createSound(.{ .channels = 2, .rate = rate, .samples = &samples });
    const bus = try audio_.createBus(.{});
    _ = try audio_.play(.{ .sound = sound, .bus = bus });
    _ = try audio_.play(.{ .sound = kept, .looping = true });
    var out: [2 * 50]f32 = undefined;
    mixer.render(&out);
    try audio_.destroySound(sound);
    mixer.pump();
    try audio_.destroyBus(bus);
    mixer.render(&out);
    mixer.pump();
    // One destroyed and never taken by the audio thread, freed by `deinit`.
    const unheard = try audio_.createSound(.{ .channels = 2, .rate = rate, .samples = &samples });
    try audio_.destroySound(unheard);
}

test "each allocation failing in turn fails the call with out of memory and leaks nothing" {
    try testing.checkAllAllocationFailures(testing.allocator, playThrough, .{});
}

test "the audio thread rendering while the app's thread plays, stops and destroys ends every voice once" {
    var mixer: Mixer = try .init(testing.allocator, .{ .max_voices = 16, .command_capacity = 64 });
    defer mixer.deinit();
    const audio_ = mixer.audio();
    const short = steadyStereo(37, 1000, 1000);

    const Renderer = struct {
        fn run(target: *Mixer, done: *std.atomic.Value(bool)) void {
            var out: [2 * 61]f32 = undefined;
            while (!done.load(.acquire)) target.render(&out);
        }
    };
    var done: std.atomic.Value(bool) = .init(false);
    const thread = try std.Thread.spawn(.{}, Renderer.run, .{ &mixer, &done });
    defer {
        done.store(true, .release);
        thread.join();
    }

    var played: usize = 0;
    var refusals: usize = 0;
    var sound = try audio_.createSound(.{ .channels = 2, .rate = rate, .samples = &short });
    while (played < 3000) {
        const voice = audio_.play(.{ .sound = sound, .looping = played % 3 == 0 }) catch |err| switch (err) {
            error.VoiceCapacityExceeded, error.CommandQueueFull => {
                // Slots and room come back as the audio thread ends voices and takes commands; never
                // coming back is the failure.
                refusals += 1;
                if (refusals > 10_000_000) return error.TestVoicesNeverEnd;
                mixer.pump();
                continue;
            },
            else => return err,
        };
        played += 1;
        if (played % 5 == 0) audio_.stop(voice, .zero) catch mixer.pump();
        if (played % 50 == 0) {
            // A sound swapped while voices of it play: the old is freed once they are let go.
            audio_.destroySound(sound) catch |err| switch (err) {
                error.CommandQueueFull => continue,
                else => return err,
            };
            sound = try audio_.createSound(.{ .channels = 2, .rate = rate, .samples = &short });
        }
    }
    try audio_.destroySound(sound);
    // Every voice ends — the loops with their sounds — and every end is collected once.
    var tries: usize = 0;
    while (mixer.voices.count() > 0 and tries < 1_000_000) : (tries += 1) {
        mixer.pump();
        std.Thread.yield() catch {};
    }
    try testing.expectEqual(0, mixer.voices.count());
}

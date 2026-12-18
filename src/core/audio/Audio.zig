//! Audio: sounds, the voices playing them, the buses they play into and the listener placed voices
//! are heard by — a view of a mixer rooted at one bus, as whoever runs an app provides it.
//!
//! # A view
//!
//! **An `Audio` is rooted at a bus** (`master`): a bus made with no parent is made under it, a voice
//! played with no bus plays into it, and `setListener` places its listener. `viewAt` is the same mixer
//! rooted at another bus, which is how a host gives what it runs a part of its own mixer that it can
//! pause, silence and end whole.
//!
//! # Threads
//!
//! **Every call is made on one thread**, the app's — checked in a debug build. The mixing itself runs on
//! the platform's audio thread; a call queues what it asks, which the audio thread takes at the start
//! of its next block, so a call returns at once and never waits for it. A queue that is full refuses
//! the call by name (`error.CommandQueueFull`), changing nothing.
//!
//! # Handles
//!
//! **The implementation mints the handles** it returns, as a GPU backend does (`src/core/CLAUDE.md`).
//! A sound's and a bus's are never reused, and a call naming one that was destroyed is
//! `error.SoundNotFound` or `error.BusNotFound`. A voice's is a generational slot, and a call on a
//! voice that ended does nothing (`Voice`).
//!
//! # Destroying
//!
//! **A destroy returns at once and never waits for the audio thread.** `destroySound` stops every voice
//! playing the sound and frees its frames once the audio thread has let them go; `destroyBus` takes
//! every bus and voice under it.

const std = @import("std");
const math = @import("math");
const boundary = @import("../boundary/boundary.zig");

const Audio = @This();

pub const Sound = @import("sound.zig");
pub const Voice = @import("voice.zig");
pub const Bus = @import("bus.zig");

/// What the calls can fail with: one set for the interface, so an error crosses a binary boundary by
/// name (`core.boundary`).
pub const Error = error{
    OutOfMemory,
    /// A sound handle that names no sound: never made here, or destroyed.
    SoundNotFound,
    /// A sound of no frames.
    SoundEmpty,
    /// A sound of other than one or two channels.
    SoundChannelsUnsupported,
    /// A sound's rate outside `Sound.min_rate` to `Sound.max_rate`.
    SoundRateOutOfRange,
    /// A sound's samples that are not a whole number of frames.
    SoundLengthMismatch,
    /// A bus handle that names no bus: never made here, or destroyed with a bus above it.
    BusNotFound,
    /// A bus the call cannot take: the view's own root or a bus above it, which `destroyBus` refuses,
    /// since destroying it would take the view's root with it.
    BusInvalid,
    /// As many buses as the mixer holds.
    BusCapacityExceeded,
    /// As many voices playing as the mixer holds.
    VoiceCapacityExceeded,
    /// A volume outside 0 to `Voice.max_volume`, or not a number.
    VolumeOutOfRange,
    /// A pitch outside `Voice.min_pitch` to `Voice.max_pitch`.
    PitchOutOfRange,
    /// A pan outside -1 to 1.
    PanOutOfRange,
    /// A `Voice.Spatial` whose `min_distance` is not greater than zero, or whose `max_distance` is less
    /// than it or not finite.
    SpatialRangeInvalid,
    /// A position that is not a finite point.
    PositionInvalid,
    /// A listener that is not a finite point or whose rotation is not a unit quaternion.
    ListenerInvalid,
    /// The queue to the audio thread is full: the call changed nothing.
    CommandQueueFull,
    Unexpected,
};

ctx: *anyopaque,
vtab: *const VTab,
/// The bus this view is rooted at.
root: Bus.Handle,

/// The bus this view is rooted at: the parent of a bus made with none, the bus a voice played with
/// none plays into, and the bus `setListener` places a listener on.
pub fn master(self: Audio) Bus.Handle {
    return self.root;
}

/// The same mixer, rooted at `bus`. What a host lends what it runs, so everything that runs makes,
/// plays and places is under a bus the host controls.
pub fn viewAt(self: Audio, bus: Bus.Handle) Audio {
    return .{ .ctx = self.ctx, .vtab = self.vtab, .root = bus };
}

/// A sound of `desc`'s frames, copied. Each refusal is by name: `error.SoundEmpty`,
/// `error.SoundChannelsUnsupported`, `error.SoundRateOutOfRange`, `error.SoundLengthMismatch`.
pub fn createSound(self: Audio, desc: Sound.Desc) Error!Sound.Handle {
    return self.vtab.createSound(self.ctx, desc) catch |err| return boundary.receive(Error, err);
}

/// Stop every voice playing `sound`, and free its frames once the audio thread has let them go. The
/// handle names nothing from now on.
pub fn destroySound(self: Audio, sound: Sound.Handle) Error!void {
    return self.vtab.destroySound(self.ctx, sound) catch |err| return boundary.receive(Error, err);
}

/// A voice playing `desc.sound` into `desc.bus`, or the view's root. `error.VoiceCapacityExceeded`
/// while as many voices play as the mixer holds; each value out of its range is refused by name.
pub fn play(self: Audio, desc: Voice.Desc) Error!Voice.Handle {
    return self.vtab.play(self.ctx, self.root, desc) catch |err| return boundary.receive(Error, err);
}

/// End `voice`, fading out over `fade` first; zero ends it at once.
pub fn stop(self: Audio, voice: Voice.Handle, fade: std.Io.Duration) Error!void {
    return self.vtab.stop(self.ctx, voice, fade) catch |err| return boundary.receive(Error, err);
}

/// Hold `voice` where it is, silent, or go on from there.
pub fn setPaused(self: Audio, voice: Voice.Handle, paused: bool) Error!void {
    return self.vtab.setPaused(self.ctx, voice, paused) catch |err| return boundary.receive(Error, err);
}

/// Move `voice`'s volume to `volume`, 0 to `Voice.max_volume`, over `ramp`; zero is at once.
pub fn setVolume(self: Audio, voice: Voice.Handle, volume: f32, ramp: std.Io.Duration) Error!void {
    return self.vtab.setVolume(self.ctx, voice, volume, ramp) catch |err| return boundary.receive(Error, err);
}

pub fn setPitch(self: Audio, voice: Voice.Handle, pitch: f32) Error!void {
    return self.vtab.setPitch(self.ctx, voice, pitch) catch |err| return boundary.receive(Error, err);
}

/// An unplaced voice's pan (`Voice.Desc.pan`). A placed voice is panned by its place, which this
/// leaves as it is.
pub fn setPan(self: Audio, voice: Voice.Handle, pan: f32) Error!void {
    return self.vtab.setPan(self.ctx, voice, pan) catch |err| return boundary.receive(Error, err);
}

/// Whether `voice` is still playing, paused included: false once it was stopped, or once the audio
/// thread has reported that it ran out, which a host's once-a-frame call to its mixer collects.
pub fn isPlaying(self: Audio, voice: Voice.Handle) bool {
    return self.vtab.isPlaying(self.ctx, voice);
}

/// Move placed voices, a frame's worth at once: every update or, refused, none. An update for a voice
/// that ended is skipped.
pub fn setPositions(self: Audio, updates: []const Voice.PositionUpdate) Error!void {
    return self.vtab.setPositions(self.ctx, updates) catch |err| return boundary.receive(Error, err);
}

/// A bus under `desc.parent`, or the view's root, at volume 1, neither muted nor paused, with no
/// listener of its own.
pub fn createBus(self: Audio, desc: Bus.Desc) Error!Bus.Handle {
    return self.vtab.createBus(self.ctx, self.root, desc) catch |err| return boundary.receive(Error, err);
}

/// `bus`, every bus under it and every voice playing into any of them. The view's own root, and every
/// bus above it, are `error.BusInvalid`: destroying one would take the view's root with it.
pub fn destroyBus(self: Audio, bus: Bus.Handle) Error!void {
    return self.vtab.destroyBus(self.ctx, self.root, bus) catch |err| return boundary.receive(Error, err);
}

/// Move `bus`'s volume, which multiplies everything under it, to `volume` over `ramp`: a gain, 0 to
/// `Voice.max_volume`, as a voice's is.
pub fn setBusVolume(self: Audio, bus: Bus.Handle, volume: f32, ramp: std.Io.Duration) Error!void {
    return self.vtab.setBusVolume(self.ctx, bus, volume, ramp) catch |err| return boundary.receive(Error, err);
}

/// Silence everything under `bus`, which plays on unheard.
pub fn setBusMuted(self: Audio, bus: Bus.Handle, muted: bool) Error!void {
    return self.vtab.setBusMuted(self.ctx, bus, muted) catch |err| return boundary.receive(Error, err);
}

/// Hold everything under `bus` where it is, silent, or go on from there.
pub fn setBusPaused(self: Audio, bus: Bus.Handle, paused: bool) Error!void {
    return self.vtab.setBusPaused(self.ctx, bus, paused) catch |err| return boundary.receive(Error, err);
}

/// Where the view's listener is and which way it faces — a camera's placement, `forward` the way it
/// looks and `right` its right ear. The placed voices under the view's root hear it, unless a bus
/// between has a listener of its own. Its scale is unused. A 2D world's listener is its camera's
/// `math.Transform3D.fromTransform2D`.
pub fn setListener(self: Audio, listener: math.Transform3D) Error!void {
    return self.vtab.setListener(self.ctx, self.root, listener) catch |err| return boundary.receive(Error, err);
}

/// The entries taking a bus root are told the view's: what a bus or voice with no parent goes under,
/// and what a listener places.
pub const VTab = struct {
    createSound: *const fn (*anyopaque, Sound.Desc) Error!Sound.Handle,
    destroySound: *const fn (*anyopaque, Sound.Handle) Error!void,
    play: *const fn (*anyopaque, Bus.Handle, Voice.Desc) Error!Voice.Handle,
    stop: *const fn (*anyopaque, Voice.Handle, std.Io.Duration) Error!void,
    setPaused: *const fn (*anyopaque, Voice.Handle, bool) Error!void,
    setVolume: *const fn (*anyopaque, Voice.Handle, f32, std.Io.Duration) Error!void,
    setPitch: *const fn (*anyopaque, Voice.Handle, f32) Error!void,
    setPan: *const fn (*anyopaque, Voice.Handle, f32) Error!void,
    isPlaying: *const fn (*anyopaque, Voice.Handle) bool,
    setPositions: *const fn (*anyopaque, []const Voice.PositionUpdate) Error!void,
    createBus: *const fn (*anyopaque, Bus.Handle, Bus.Desc) Error!Bus.Handle,
    destroyBus: *const fn (*anyopaque, Bus.Handle, Bus.Handle) Error!void,
    setBusVolume: *const fn (*anyopaque, Bus.Handle, f32, std.Io.Duration) Error!void,
    setBusMuted: *const fn (*anyopaque, Bus.Handle, bool) Error!void,
    setBusPaused: *const fn (*anyopaque, Bus.Handle, bool) Error!void,
    setListener: *const fn (*anyopaque, Bus.Handle, math.Transform3D) Error!void,
};

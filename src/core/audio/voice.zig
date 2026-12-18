//! A voice: one sound playing, into a bus, from the moment `Audio.play` returns until it ends — a
//! one-shot reaching its last frame, or a stop.
//!
//! **A call on a voice that ended does nothing.** A voice ends on the audio thread, when its sound
//! runs out, so a caller cannot know the moment; its handle is a generational slot, so a voice played
//! later into the same slot is never reached through an old handle.

const std = @import("std");
const math = @import("math");
const utils = @import("utils");
const Sound = @import("sound.zig");
const Bus = @import("bus.zig");

pub const Handle = utils.SlotHandle(.voice);

/// The pitches a voice may play at, as a rate: 2 is an octave up and twice as fast, 0.5 an octave
/// down.
pub const min_pitch: f32 = 1.0 / 16.0;
pub const max_pitch: f32 = 16.0;

/// The loudest a voice's volume or a bus's may be, as a gain: 1000, +60 dB. Buses multiply down a
/// chain, and what a chain multiplies to is held at it too.
pub const max_volume: f32 = 1000;

pub const Desc = struct {
    sound: Sound.Handle,
    /// The bus it plays into; `null` is the root of the view it is played through.
    bus: ?Bus.Handle = null,
    /// A gain, 0 silent and 1 the sound as it is; more is louder, up to `max_volume`.
    volume: f32 = 1,
    /// A rate, `min_pitch` to `max_pitch`.
    pitch: f32 = 1,
    /// From its last frame back to its first until stopped; otherwise it ends after its last.
    looping: bool = false,
    /// Made paused, its first frame waiting for `setPaused(voice, false)`.
    start_paused: bool = false,
    /// Rising from silence to `volume` over this long from its first frame; zero starts at `volume`.
    fade_in: std.Io.Duration = .zero,
    /// Where an unplaced voice sits between the speakers, -1 left to 1 right: a mono sound by an
    /// equal-power law, its two gains' squares summing to one; a stereo one by balance, 0 leaving both
    /// channels as they are. A placed voice's pan comes from its place.
    pan: f32 = 0,
    placement: Placement = .none,
    /// How a placed voice is heard by distance. An unplaced voice's is unused.
    spatial: Spatial = .{},
};

/// Where a voice is.
pub const Placement = union(enum) {
    /// Nowhere: heard as it is, panned by `Desc.pan`.
    none,
    /// At a point in the world, in the units the listener is placed in: attenuated by its distance
    /// from the listener and panned by which side of it it is on, a stereo sound mixed to mono first.
    /// A 2D world places at its x and y with z 0. Moved by `Audio.setPositions`.
    at: math.Vec3f,
};

/// How a placed voice is heard by its distance from the listener.
pub const Spatial = struct {
    /// Within this distance, heard at its whole volume. Greater than zero.
    min_distance: f32 = 1,
    /// Past this distance, heard no quieter than at it. At least `min_distance`, and finite.
    max_distance: f32 = 100,
    rolloff: Rolloff = .inverse,
};

/// How a voice's gain falls between `min_distance` and `max_distance`, d its distance clamped to them.
pub const Rolloff = enum {
    /// `min_distance / d`: how a sound's pressure falls in the open.
    inverse,
    /// From 1 at `min_distance` straight down to 0 at `max_distance`.
    linear,
    /// `(min_distance / d)²`: the inverse squared, falling faster with distance.
    exponential,
};

/// A placed voice moved: what `Audio.setPositions` takes, a frame's worth at a time. A voice played
/// unplaced is placed from then on.
pub const PositionUpdate = struct {
    voice: Handle,
    position: math.Vec3f,
};

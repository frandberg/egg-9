//! What passes between the app's thread and the audio thread: commands one way, events the other,
//! each a fixed size so a ring of them never allocates.

const math = @import("math");
const core = @import("core");
const SoundData = @import("SoundData.zig");

const Voice = core.Audio.Voice;

/// A bus, as both threads name it: its slot in the mixer's buses.
pub const BusIndex = u16;

/// What the app's thread asks the audio thread, taken at the start of its next `render` in the order
/// asked. A command naming a voice that already ended is dropped there.
pub const Command = union(enum) {
    play: Play,
    stop: struct { voice: Voice.Handle, fade_frames: u32 },
    set_paused: struct { voice: Voice.Handle, paused: bool },
    set_volume: struct { voice: Voice.Handle, volume: f32, ramp_frames: u32 },
    set_pitch: struct { voice: Voice.Handle, pitch: f32 },
    set_pan: struct { voice: Voice.Handle, pan: f32 },
    /// Placed from then on, if it was not.
    set_position: struct { voice: Voice.Handle, position: math.Vec3f },
    create_bus: struct { bus: BusIndex, parent: BusIndex },
    /// The bus and every voice playing into it; its children are destroyed by commands of their own.
    destroy_bus: BusIndex,
    set_bus_volume: struct { bus: BusIndex, volume: f32, ramp_frames: u32 },
    set_bus_muted: struct { bus: BusIndex, muted: bool },
    set_bus_paused: struct { bus: BusIndex, paused: bool },
    set_listener: struct { bus: BusIndex, listener: math.Transform3D },
    /// Stop every voice playing the sound and hand it back (`Event.sound_released`).
    release_sound: *const SoundData,
};

pub const Play = struct {
    /// The slot it plays in, and the generation the app's thread gave it.
    voice: Voice.Handle,
    sound: *const SoundData,
    bus: BusIndex,
    volume: f32,
    pitch: f32,
    looping: bool,
    paused: bool,
    fade_in_frames: u32,
    pan: f32,
    placement: ?math.Vec3f,
    spatial: Voice.Spatial,
};

/// What the audio thread tells the app's thread, collected once a frame (`Mixer.pump`).
pub const Event = union(enum) {
    /// The voice ended — ran out, or was stopped — and its slot is the app's thread's to reuse.
    voice_ended: Voice.Handle,
    /// No voice plays the sound any longer: its frames are the app's thread's to free.
    sound_released: *const SoundData,
};

//! The audio a program asks for: how much its mixer holds (`AudioConfig`). Which output it is built on
//! is its target's (`AudioApi`).

/// The audio outputs a program can be built on, one at a time: its target's — Core Audio on macOS —
/// never the program's. The build reads this file too (`build/app/install.zig`), so the build and the
/// runtime name the outputs alike.
pub const AudioApi = enum { coreaudio };

/// How much a program's mixer holds, all of it allocated when the mixer is made: what the mixer is
/// made with (`mixer.Mixer.init`), the same on any output — `.audio = .{}` takes these. A count of
/// zero is a compile error (`Config.validate`).
pub const AudioConfig = struct {
    /// The most voices playing at once, at least one; one more is `error.VoiceCapacityExceeded`.
    max_voices: u32 = 128,
    /// The most buses, the root among them, at least one; one more is `error.BusCapacityExceeded`.
    max_buses: u16 = 64,
    /// The most calls queued between two of the audio thread's blocks, at least one, rounded up to a
    /// power of two; one more is `error.CommandQueueFull`. A block is a few milliseconds, so this is a
    /// frame's calls several times over.
    command_capacity: u32 = 1024,
};

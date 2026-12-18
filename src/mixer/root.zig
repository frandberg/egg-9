//! The mixer: `core.Audio` in portable Zig — voices resampled to one rate, a tree of buses, fades,
//! pitch and placement — rendered on the platform's audio thread by whatever output calls it.

/// The mixer: `audio()` on the app's thread, `render` on the audio thread, `pump` once a frame.
pub const Mixer = @import("Mixer.zig");

test {
    // Zig collects tests only from files the root pulls in for analysis.
    _ = @import("Mixer.zig");
    _ = @import("Graph.zig");
    _ = @import("command.zig");
    _ = @import("resample.zig");
    _ = @import("ring.zig");
    _ = @import("spatial.zig");
    _ = @import("SoundData.zig");
}

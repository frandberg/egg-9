//! The platform's audio output on macOS: AudioToolbox's default output unit calling a render function
//! from Core Audio's real-time thread (`src/coreaudio/CLAUDE.md`).

/// The default output unit, started and stopped.
pub const Output = @import("Output.zig");

test {
    // Every file is named, tests or not, so a test written later runs the day it is written.
    _ = @import("Output.zig");
    _ = @import("tests/output.zig");
}

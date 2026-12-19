//! The audio output the program is built on: one, its target's (`install_options.audio`,
//! `build/app/App.zig`), each output's runtime part a file of its own in `audio/`. Every file has the
//! same declarations, which the runtime uses. The output nothing hears, which a headless run and a
//! machine with no output device play through, is every target's (`audio/SilentOutput.zig`).

const install_options = @import("install_options");

const chosen = switch (install_options.audio) {
    .coreaudio => @import("audio/coreaudio.zig"),
};

/// The output: `initOutput(desc)` for a format and a render function, `start`, and `deinit`, which
/// stops it first and returns once no call of the render function runs.
pub const Output = chosen.Output;
/// The output made for a format and a render function, not yet started; `null` on a machine with no
/// output device.
pub const initOutput = chosen.initOutput;
pub const InitError = chosen.InitError;
pub const StartError = chosen.StartError;

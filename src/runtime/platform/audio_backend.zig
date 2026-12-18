//! The audio output the program is built on: one, its target's (`install_options.audio`,
//! `build/app/App.zig`), each output's runtime part a file of its own in `audio/`. Every file has the
//! same declarations, which the runtime uses.

const install_options = @import("install_options");

const chosen = switch (install_options.audio) {
    .coreaudio => @import("audio/coreaudio.zig"),
};

/// The output: `init(desc)` for a format and a render function, `start`, and `deinit`, which stops
/// it first and returns once no call of the render function runs.
pub const Output = chosen.Output;
pub const InitError = chosen.InitError;
pub const StartError = chosen.StartError;

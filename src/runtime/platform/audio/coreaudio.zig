//! Core Audio in the runtime: AudioToolbox's default output unit (`coreaudio_api`), calling the
//! function it is handed — the mixer's `render` — from Core Audio's real-time thread, and following
//! the system's default device as it changes.

const coreaudio = @import("coreaudio_api");

/// The output: made for a format and a render function (`Output.Desc`), started, and stopped by
/// `deinit`, which returns once no call of the render function runs.
pub const Output = coreaudio.Output;
pub const InitError = Output.InitError;
pub const StartError = Output.StartError;

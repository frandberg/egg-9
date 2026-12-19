//! Core Audio in the runtime: AudioToolbox's default output unit (`coreaudio_api`), calling the
//! function it is handed — the mixer's `render` — from Core Audio's real-time thread, and following
//! the system's default device as it changes.

const coreaudio = @import("coreaudio_api");

/// The output: made for a format and a render function (`initOutput`), started, and stopped by
/// `deinit`, which returns once no call of the render function runs.
pub const Output = coreaudio.Output;
/// What `initOutput` fails with: every failure of the unit's but the machine having no output device.
pub const InitError = error{ OutputFormatUnsupported, Unexpected };
pub const StartError = Output.StartError;

/// The default output unit made for `desc`, not yet started; `null` on a machine with no output device
/// (`error.OutputDeviceMissing`), which the runtime meets with the silent output.
pub fn initOutput(desc: Output.Desc) InitError!?Output {
    return Output.init(desc) catch |err| switch (err) {
        error.OutputDeviceMissing => null,
        else => |e| e,
    };
}

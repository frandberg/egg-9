//! A sound: frames of 16-bit samples at a rate of their own, which voices play. Made from frames a
//! caller hands over, which the implementation copies (`Audio.createSound`).

const utils = @import("utils");

pub const Handle = utils.DistinctInt(.sound, u32);

/// The rates a sound may have, in frames per second: from a telephone's to a studio's. A voice
/// resamples whatever its sound's rate is to the mixer's, so any rate between plays at its pitch.
pub const min_rate: u32 = 8_000;
pub const max_rate: u32 = 192_000;

pub const Desc = struct {
    /// One (mono) or two (stereo, left first in each frame).
    channels: u8,
    /// Frames per second, `min_rate` to `max_rate`.
    rate: u32,
    /// The frames, interleaved: `channels` samples each, so `samples.len` is a whole number of
    /// frames. Copied; the caller may free them once `createSound` returns.
    samples: []const i16,
};

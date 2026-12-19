//! A loaded sound asset: the sound the mixer made of it, with its channels and how long it plays —
//! what `Assets.sound` hands back, as `Texture` is what `Assets.texture` does.
//!
//! **The sound is the asset's**: it is destroyed with the asset's last unload, or replaced by a reload,
//! either of which stops every voice playing it (`Audio.destroySound`). Play it through the `Audio` the
//! app is handed; never destroy it yourself.

const std = @import("std");
const Audio = @import("../audio/Audio.zig");

const Sound = @This();

/// The mixer's sound, to play (`Audio.play`'s `Voice.Desc.sound`).
handle: Audio.Sound.Handle,
/// One (mono) or two (stereo).
channels: u8,
/// How long it plays once at its own pitch: its frames at its rate.
duration: std.Io.Duration,

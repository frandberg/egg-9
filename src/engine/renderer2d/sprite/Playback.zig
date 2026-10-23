//! An animation playing: which one, and how far in. Live state, as a quad is — an app keeps one per
//! animated sprite, advances it each update and draws the frame it names. Which frame shows at a time
//! is the animation's own question (`Assets.Atlas.Animation.findFrame`); this is only the clock.

const std = @import("std");
const core = @import("core");
const SpriteAnimation = @import("SpriteAnimation.zig");

const Atlas = core.Assets.Atlas;
const Playback = @This();

/// The animation, by its index in the atlas (`Atlas.animation`, or an `<atlas>_animations` constant).
animation: u32,
/// Seconds played, at `speed`.
elapsed: f32 = 0,
speed: f32 = 1,
playing: bool = true,

/// What a `SpriteAnimation` component starts playing — its first state, found in `atlas` — with no
/// transition taken: an animator's start, as a preview shows it. `null` for no state, or a first state
/// the atlas lacks.
pub fn fromComponent(atlas: Atlas, component: SpriteAnimation) ?Playback {
    if (component.states.len == 0) return null;
    const start = component.states.constSlice()[0];
    const index = atlas.findAnimation(start.name.text()) orelse return null;
    return .{ .animation = index, .speed = start.speed, .playing = component.playing };
}

/// Moves the clock on by `dt` seconds, at `speed`, while playing.
pub fn advance(self: *Playback, dt: f32) void {
    if (self.playing) self.elapsed += dt * self.speed;
}

/// Plays `animation` from its start — unless it is the one playing, which carries on, so calling it
/// every update with a state's animation is how a character switches between them.
pub fn play(self: *Playback, animation: u32) void {
    if (self.animation == animation) return;
    self.animation = animation;
    self.elapsed = 0;
}

/// The frame showing now, or `null` when the atlas has no such animation.
pub fn findFrame(self: Playback, atlas: Atlas) ?Atlas.Animation.Frame {
    const animation = atlas.animation(self.animation) orelse return null;
    return animation.findFrame(self.elapsed);
}

test "the clock runs at its speed while playing, and a switch restarts only a different animation" {
    var playback: Playback = .{ .animation = 0, .speed = 2 };
    playback.advance(0.25);
    try std.testing.expectEqual(@as(f32, 0.5), playback.elapsed);
    playback.play(0);
    try std.testing.expectEqual(@as(f32, 0.5), playback.elapsed);
    playback.play(1);
    try std.testing.expectEqual(@as(f32, 0), playback.elapsed);
    playback.playing = false;
    playback.advance(1);
    try std.testing.expectEqual(@as(f32, 0), playback.elapsed);
}

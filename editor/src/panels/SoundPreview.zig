//! A sound heard from the Assets panel: played once through the editor's own mixer, on a bus of the
//! preview's under the mixer's root — apart from the bus a played game is lent, so stopping or pausing
//! the game leaves it alone — and loaded through the editor's assets, as the panel's other previews
//! are. One plays at a time.
//!
//! **Headless, or with no output device, it plays silently**: the runtime's silent output renders the
//! mixer by the time passed, so a preview ends when it would have. A device that stops calling while the
//! editor runs holds every voice where it is, `isPlaying` true (`src/mixer/CLAUDE.md`): the preview then
//! shows Stop until it is stopped, which is all it can know.

const std = @import("std");
const engine = @import("egg-9");

const Audio = engine.Audio;

const log = std.log.scoped(.editor);

const SoundPreview = @This();

/// The preview's bus, made the first time something plays, and the mixer that made it.
bus: ?Bus = null,
/// What plays, if anything has since the last stop.
playing: ?Playing = null,

pub const Bus = struct {
    audio: Audio,
    handle: Audio.Bus.Handle,
};

pub const Playing = struct {
    sound: engine.asset.SoundHandle,
    voice: Audio.Voice.Handle,
};

/// How long a stop fades over: long enough not to click.
const stop_fade: std.Io.Duration = .fromMilliseconds(10);

/// What `play` fails with: the sound's load — not built yet, a file it refuses — and what the mixer
/// refuses, its queue full among them. Out of memory is either's.
pub const PlayError = engine.Assets.Error || Audio.Error;

/// The bus destroyed, and what plays on it with it. One the mixer has no room to destroy now is left to
/// the mixer, which goes with the editor.
pub fn deinit(self: *SoundPreview) void {
    const bus = self.bus orelse return;
    bus.audio.destroyBus(bus.handle) catch |err| log.warn("the sound preview's bus is left in the mixer ({t})", .{err});
    self.* = .{};
}

/// Whether `sound` is what plays.
pub fn isPlaying(self: *const SoundPreview, sound: engine.asset.SoundHandle) bool {
    const playing = self.playing orelse return false;
    const bus = self.bus orelse return false;
    return playing.sound.eql(sound) and bus.audio.isPlaying(playing.voice);
}

/// `sound` played once from its start on the preview's bus under `audio`'s root, loaded through `owned`
/// and held there as the panel's other previews are — whatever the preview played before stopped first.
/// A failure plays nothing.
pub fn play(self: *SoundPreview, audio: Audio, owned: *engine.AssetSet, sound: engine.asset.SoundHandle) PlayError!void {
    try self.stop();
    const loaded = try owned.loadSound(sound);
    const bus = self.bus orelse made: {
        self.bus = .{ .audio = audio, .handle = try audio.createBus(.{}) };
        break :made self.bus.?;
    };
    self.playing = .{ .sound = sound, .voice = try bus.audio.play(.{ .sound = loaded.handle, .bus = bus.handle }) };
}

/// What plays stopped, fading out over a few milliseconds. A stop the mixer has no room for leaves it
/// playing, as it was.
pub fn stop(self: *SoundPreview) Audio.Error!void {
    const playing = self.playing orelse return;
    const bus = self.bus.?;
    try bus.audio.stop(playing.voice, stop_fade);
    self.playing = null;
}

/// A second of a mono sound at full scale: loud wherever a render looks.
const loud: [48_000]i16 = @splat(std.math.maxInt(i16));

/// Assets serving one sound, made in a real mixer when it is loaded, as the runtime's manager makes one.
const OneSound = struct {
    audio: Audio,
    made: ?Audio.Sound.Handle = null,
    loads: u32 = 0,

    fn loadSound(ctx: *anyopaque, _: engine.asset.SoundHandle) anyerror!void {
        const self: *OneSound = @ptrCast(@alignCast(ctx));
        self.loads += 1;
        if (self.made == null) self.made = try self.audio.createSound(.{ .channels = 1, .rate = 48_000, .samples = &loud });
    }
    fn wait(_: *anyopaque, _: engine.asset.Handle) anyerror!void {}
    fn sound(ctx: *anyopaque, _: engine.asset.SoundHandle) ?engine.Assets.Sound {
        const self: *OneSound = @ptrCast(@alignCast(ctx));
        return .{ .handle = self.made orelse return null, .channels = 1, .duration = .fromSeconds(1) };
    }
    fn unload(_: *anyopaque, _: engine.asset.Handle) void {}
};

/// The largest magnitude in the last of `blocks` blocks of 128 frames `mixer` — a `*Mixer` — renders,
/// past any ramp the ones before end.
fn renderLoudness(mixer: anytype, blocks: usize) f32 {
    var out: [2 * 128]f32 = undefined;
    for (0..blocks) |_| mixer.render(&out);
    var loudest: f32 = 0;
    for (out) |sample| loudest = @max(loudest, @abs(sample));
    return loudest;
}

test "a sound previewed plays on a bus of its own, which a game's bus ending leaves playing, until it is stopped" {
    const Mixer = @import("mixer").Mixer;
    var mixer: Mixer = try .init(std.testing.allocator, .{});
    defer mixer.deinit();
    const host = mixer.audio();
    var served: OneSound = .{ .audio = host };
    const vtab = comptime @import("../assets/assets_overlay.zig").fake(struct {
        pub const loadSound = OneSound.loadSound;
        pub const wait = OneSound.wait;
        pub const sound = OneSound.sound;
        pub const unload = OneSound.unload;
    });
    var owned = engine.AssetSet.init(std.testing.allocator, .{ .ctx = &served, .vtab = &vtab });
    defer owned.deinit();
    const hum: engine.asset.SoundHandle = .fromInt(0x00000000_0000_4000_8000_0000000000c1);
    var preview: SoundPreview = .{};
    var ended = false;
    defer if (!ended) preview.deinit();

    // A game's bus, as play lends one.
    const game = try host.createBus(.{});
    try preview.play(host, &owned, hum);
    try std.testing.expect(preview.isPlaying(hum));
    try std.testing.expect(!preview.isPlaying(.fromInt(0x00000000_0000_4000_8000_0000000000c2)));
    try std.testing.expect(renderLoudness(&mixer, 2) > 0.5);
    // On the preview's bus, under the mixer's root and not the root itself: silenced with that bus alone.
    const bus = preview.bus.?.handle;
    try std.testing.expect(!bus.eql(host.master()) and !bus.eql(game));
    try host.setBusMuted(bus, true);
    try std.testing.expectEqual(@as(f32, 0), renderLoudness(&mixer, 2));
    try host.setBusMuted(bus, false);
    // A game's play ending takes its bus and everything under it — not the preview.
    try host.destroyBus(game);
    try std.testing.expect(renderLoudness(&mixer, 2) > 0.5);
    try std.testing.expect(preview.isPlaying(hum));

    try preview.stop();
    try std.testing.expect(!preview.isPlaying(hum));
    // Past the fade, 480 frames: silent.
    try std.testing.expectEqual(@as(f32, 0), renderLoudness(&mixer, 5));
    mixer.pump();
    // Played again, from the sound the editor's assets hold already.
    try preview.play(host, &owned, hum);
    try std.testing.expect(renderLoudness(&mixer, 2) > 0.5);
    try std.testing.expectEqual(@as(u32, 1), served.loads);

    // Its end takes its bus, and what plays on it.
    preview.deinit();
    ended = true;
    try std.testing.expectError(error.BusNotFound, host.setBusVolume(bus, 1, .zero));
    try std.testing.expectEqual(@as(f32, 0), renderLoudness(&mixer, 2));
}

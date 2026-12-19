//! The audio system: entities' sources, each a `Source` placed by its entity and playing its voice, reached
//! by a handle (`add`). A live world keeps one and moves each source with its entity (`setPosition`);
//! an app with a layout of its own uses it alike.
//!
//! **Its voices play into the bus of the `Audio` it is made with** — a view's root (`Audio.viewAt`), so
//! one world's sources go into one bus the app chose and can pause, silence or end whole. The listener
//! is the app's to place on that view (`Audio.setListener`).
//!
//! **Positions reach the mixer once a frame** (`flush`): a source moved many times between two frames
//! is sent where it ended, and every moved source in as few calls as the batch takes.
//!
//! **A source's sound is resolved each time it plays**, through the `AssetSet` it was added through,
//! which holds the sound asset: a reload replaces the sound, stopping the voice playing it, and the
//! next `play` plays the new one.

const std = @import("std");
const math = @import("math");
const utils = @import("utils");
const core = @import("core");
const AssetSet = @import("../assets/AssetSet.zig");
const Source = @import("Source.zig");

const Audio = core.Audio;
const Voice = Audio.Voice;

const log = std.log.scoped(.engine);

const SourceSet = @This();

/// A source's identity in the set.
pub const Handle = utils.SlotHandle(.audio_source);

const Entry = struct {
    source: Source,
    /// Where it is heard from, its entity's place; `null` for one heard unplaced, which never moves.
    position: ?math.Vec3f,
    /// The voice it last played, which may have ended since.
    voice: ?Voice.Handle = null,
    /// Moved since its place was last handed to the mixer (`flush`).
    moved: bool = false,
};

audio: Audio,
entries: utils.SlotMap(.audio_source, Entry),

/// A set whose voices play through `audio`, into its view's root bus.
pub fn init(allocator: std.mem.Allocator, audio: Audio) SourceSet {
    return .{ .audio = audio, .entries = .init(allocator) };
}

/// Every source's voice stopped at once, and the sources freed.
pub fn deinit(self: *SourceSet) void {
    var it = self.entries.iterator();
    while (it.next()) |entry| self.stopVoice(entry.value.*);
    self.entries.deinit();
}

/// What `play` fails with: the sound not loaded through the set it is resolved from, and the mixer's
/// refusals — a full voice pool or queue, a volume, pitch or spatial range out of its bounds, a position
/// not a finite point.
pub const PlayError = Audio.Error || error{AssetNotLoaded};
/// What `add` fails with: the sound's load, out of memory, and `play`'s refusals for a source that
/// plays at once.
pub const AddError = core.Assets.Error || PlayError;

/// `source` added at `at` — its entity's place in the world, or `null` to be heard unplaced — its
/// sound loaded through `assets`, which holds it, and played at once if it says `autoplay`. On an error
/// nothing is added.
pub fn add(self: *SourceSet, assets: *AssetSet, source: Source, at: ?math.Vec3f) AddError!Handle {
    _ = try assets.loadSound(source.sound);
    const handle = try self.entries.create(.{ .source = source, .position = at });
    errdefer self.entries.destroy(handle);
    if (source.autoplay) try self.play(assets, handle);
    return handle;
}

/// The source's voice stopped at once, and the source removed. Nothing for a removed one.
pub fn remove(self: *SourceSet, handle: Handle) void {
    const entry = self.entries.get(handle) orelse return;
    self.stopVoice(entry.*);
    self.entries.destroy(handle);
}

/// `entry`'s voice ended now, if it still plays. Called where nothing can be returned: a queue too full
/// to take the stop leaves the voice playing, which is logged.
fn stopVoice(self: *SourceSet, entry: Entry) void {
    const playing = entry.voice orelse return;
    self.audio.stop(playing, .zero) catch |err| log.warn("a source's voice could not be stopped, and plays on: {t}", .{err});
}

/// The source played from the start, where it is, its sound resolved through `assets` — the set it was
/// added through. A voice it was still playing is stopped first: a source plays one voice. Nothing for a
/// removed source.
pub fn play(self: *SourceSet, assets: *const AssetSet, handle: Handle) PlayError!void {
    const entry = self.entries.get(handle) orelse return;
    const sound = assets.sound(entry.source.sound) orelse return error.AssetNotLoaded;
    if (entry.voice) |playing| try self.audio.stop(playing, .zero);
    entry.voice = null;
    entry.voice = try self.audio.play(entry.source.placeAt(sound.handle, entry.position));
    entry.moved = false;
}

/// The source's voice ended, fading out over `fade` first. Nothing for a removed source or one not
/// playing.
pub fn stop(self: *SourceSet, handle: Handle, fade: std.Io.Duration) Audio.Error!void {
    const entry = self.entries.get(handle) orelse return;
    const playing = entry.voice orelse return;
    try self.audio.stop(playing, fade);
    entry.voice = null;
}

/// The voice the source last played — for the mixer's other calls, `Audio.isPlaying`, `setVolume` —
/// which may have ended since; `null` for a source that has played none, or a removed one.
pub fn voice(self: *const SourceSet, handle: Handle) ?Voice.Handle {
    return (self.entries.get(handle) orelse return null).voice;
}

/// Where the source is heard from, as last handed over; `null` for one heard unplaced, or a removed one.
pub fn position(self: *const SourceSet, handle: Handle) ?math.Vec3f {
    return (self.entries.get(handle) orelse return null).position;
}

/// The source moved to `at`, its entity's place in the world: handed to the mixer by the next `flush`.
/// Nothing for a source heard unplaced, or a removed one.
pub fn setPosition(self: *SourceSet, handle: Handle, at: math.Vec3f) void {
    const entry = self.entries.get(handle) orelse return;
    if (entry.position == null) return;
    entry.position = at;
    entry.moved = true;
}

/// What `flush` fails with: the mixer's refusals of a batch (`Audio.setPositions`) — its queue full, a
/// position not a finite point.
pub const FlushError = Audio.Error;

/// Every source moved since the last flush handed to the mixer where it is now (`Audio.setPositions`),
/// once a frame. A batch refused leaves its sources and the rest to the next flush.
pub fn flush(self: *SourceSet) FlushError!void {
    var batch: [64]Voice.PositionUpdate = undefined;
    var in_batch: [64]*Entry = undefined;
    var count: usize = 0;
    var it = self.entries.iterator();
    while (it.next()) |found| {
        const entry = found.value;
        if (!entry.moved) continue;
        const live = entry.voice orelse {
            entry.moved = false;
            continue;
        };
        batch[count] = .{ .voice = live, .position = entry.position.? };
        in_batch[count] = entry;
        count += 1;
        if (count == batch.len) {
            try self.send(batch[0..count], in_batch[0..count]);
            count = 0;
        }
    }
    try self.send(batch[0..count], in_batch[0..count]);
}

/// One batch of moves handed to the mixer, its sources no longer moved.
fn send(self: *SourceSet, updates: []const Voice.PositionUpdate, entries: []const *Entry) FlushError!void {
    if (updates.len == 0) return;
    try self.audio.setPositions(updates);
    for (entries) |entry| entry.moved = false;
}

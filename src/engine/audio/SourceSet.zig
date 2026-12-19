//! The audio system: entities' sources, each a `Source` placed by its entity and playing its voice, reached
//! by a handle (`add`). A live world keeps one and moves each source with its entity (`setPosition`);
//! an app with a layout of its own uses it alike.
//!
//! **Its voices play into the bus of the `Audio` it is made with** — a view's root (`Audio.viewAt`), so
//! one world's sources go into one bus the app chose and can pause, silence or end whole. The listener
//! is the app's to place on that view (`Audio.setListener`).
//!
//! **Positions reach the mixer once a frame** (`flush`): a source moved many times between two frames
//! is sent where it ended, and every moved source in as few calls as the batch takes. A queue to the
//! audio thread too full to take them keeps them for the next frame, and a place that is no finite
//! point is dropped: each warned of once, and neither fails the frame.
//!
//! **A source's sound is resolved each time it plays**, through the `AssetSet` it was added through,
//! which holds the sound asset: a reload replaces the sound, stopping the voice playing it, and
//! `refreshSounds` — once a step, from a world's `update` — starts again from the new sound each source
//! that was playing the old one, so music and ambience come back after a rebuild.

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
    /// The voice it plays, forgotten by the first `flush` after it ends.
    voice: ?Voice.Handle = null,
    /// The mixer's sound that voice plays: what a reload that replaced the sound is told by.
    playing: ?Audio.Sound.Handle = null,
    /// Moved since its place was last handed to the mixer (`flush`).
    moved: bool = false,
};

audio: Audio,
entries: utils.SlotMap(.audio_source, Entry),
/// Whether `flush` has warned that the mixer's queue was too full for its moves, which it does once.
warned_of_full_queue: bool = false,
/// Whether `flush` has warned of a place that is no finite point, which it does once.
warned_of_invalid_position: bool = false,
/// Whether `add` has warned of a source it could find no voice for, which it does once.
warned_of_no_voice: bool = false,
/// Whether `refreshSounds` has warned of a source it could not start again, which it does once.
warned_of_no_restart: bool = false,
/// The `Assets.revision` `refreshSounds` last resolved the sounds at.
revision: u64 = 0,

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
/// What `add` fails with: the sound's load, out of memory, and `play`'s refusals of the source itself
/// for one that plays at once.
pub const AddError = core.Assets.Error || PlayError;

/// `source` added at `at` — its entity's place in the world, or `null` to be heard unplaced — its
/// sound loaded through `assets`, which holds it, and played at once if it says `autoplay`. A source
/// the mixer has no voice or no queue room for just now is added silent, as if it had not autoplayed —
/// warned of once — so a crowded scene still spawns whole; `play` tries again. On an error nothing is
/// added.
pub fn add(self: *SourceSet, assets: *AssetSet, source: Source, at: ?math.Vec3f) AddError!Handle {
    _ = try assets.loadSound(source.sound);
    const handle = try self.entries.create(.{ .source = source, .position = at });
    errdefer self.entries.destroy(handle);
    if (source.autoplay) self.play(assets, handle) catch |err| switch (err) {
        error.VoiceCapacityExceeded, error.CommandQueueFull => if (!self.warned_of_no_voice) {
            self.warned_of_no_voice = true;
            log.warn("a source autoplayed with no voice to play it ({t}): it is silent until played", .{err});
        },
        else => |e| return e,
    };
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
    entry.playing = null;
    entry.voice = try self.audio.play(entry.source.placeAt(sound.handle, entry.position));
    entry.playing = sound.handle;
    entry.moved = false;
}

/// Once the assets' revision has moved — a reload after a build — every source that was playing a sound
/// the reload replaced, which stopped it, played again from the new sound's start; the rest left as
/// they are. A source that cannot be played again — no voice free, the queue full, the sound now
/// failing to load — stays silent, warned of once. Once a step, before anything plays: a world's
/// `update` calls it.
pub fn refreshSounds(self: *SourceSet, assets: *const AssetSet) void {
    const now = assets.assets.revision();
    if (now == self.revision) return;
    self.revision = now;
    var it = self.entries.iterator();
    while (it.next()) |found| {
        const entry = found.value;
        const played = entry.playing orelse continue;
        if (entry.voice == null) continue;
        if (assets.sound(entry.source.sound)) |sound| if (sound.handle.eql(played)) continue;
        // Its voice was stopped with the sound it played.
        entry.voice = null;
        entry.playing = null;
        self.play(assets, found.handle) catch |err| if (!self.warned_of_no_restart) {
            self.warned_of_no_restart = true;
            log.warn("a source playing a sound a reload replaced could not be played again ({t}): it is silent until played", .{err});
        };
    }
}

/// The source's voice ended, fading out over `fade` first. Nothing for a removed source or one not
/// playing.
pub fn stop(self: *SourceSet, handle: Handle, fade: std.Io.Duration) Audio.Error!void {
    const entry = self.entries.get(handle) orelse return;
    const playing = entry.voice orelse return;
    try self.audio.stop(playing, fade);
    entry.voice = null;
    entry.playing = null;
}

/// The voice the source plays — for the mixer's other calls, `Audio.isPlaying`, `setVolume` — which may
/// have ended since the last `flush`; `null` for a source playing none, or a removed one.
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

/// Every source moved since the last flush handed to the mixer where it is now (`Audio.setPositions`),
/// once a frame, and every voice that ended since forgotten. A queue too full for a batch keeps it and
/// the rest for the next flush; a place that is no finite point — bad data of the app's — is dropped,
/// the source heard where it last was. Each is warned of once.
pub fn flush(self: *SourceSet) void {
    var batch: [64]Voice.PositionUpdate = undefined;
    var in_batch: [64]*Entry = undefined;
    var count: usize = 0;
    var it = self.entries.iterator();
    while (it.next()) |found| {
        const entry = found.value;
        // A one-shot that ran out: what tells a reload's `refreshSounds` it was not playing.
        if (entry.voice) |playing| if (!self.audio.isPlaying(playing)) {
            entry.voice = null;
            entry.playing = null;
        };
        if (!entry.moved) continue;
        const at = entry.position.?;
        const live = entry.voice orelse {
            entry.moved = false;
            continue;
        };
        if (!(std.math.isFinite(at.x) and std.math.isFinite(at.y) and std.math.isFinite(at.z))) {
            entry.moved = false;
            if (!self.warned_of_invalid_position) {
                self.warned_of_invalid_position = true;
                log.warn("a source was moved to a place that is no finite point; it is heard where it was", .{});
            }
            continue;
        }
        batch[count] = .{ .voice = live, .position = at };
        in_batch[count] = entry;
        count += 1;
        if (count == batch.len) {
            if (!self.send(batch[0..count], in_batch[0..count])) return;
            count = 0;
        }
    }
    _ = self.send(batch[0..count], in_batch[0..count]);
}

/// One batch of moves handed to the mixer, its sources no longer moved; whether it was taken. A queue
/// too full for it leaves them moved.
fn send(self: *SourceSet, updates: []const Voice.PositionUpdate, entries: []const *Entry) bool {
    if (updates.len == 0) return true;
    self.audio.setPositions(updates) catch |err| switch (err) {
        error.CommandQueueFull => {
            if (!self.warned_of_full_queue) {
                self.warned_of_full_queue = true;
                log.warn("the queue to the audio thread was too full for the sources' moves; they wait for the next frame", .{});
            }
            return false;
        },
        // Every place was checked a finite point, and the mixer refuses nothing else of a batch.
        else => unreachable,
    };
    for (entries) |entry| entry.moved = false;
    return true;
}

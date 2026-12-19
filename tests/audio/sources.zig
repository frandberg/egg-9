//! The engine's audio sources (`engine.audio.SourceSet`) played in a real mixer, rendered here with no
//! output, their sounds loaded through the runtime's real asset manager, headless.
//!
//! **A test that crosses modules, so it lives here** (root `CLAUDE.md`, Testing and Structure): the
//! engine never names the mixer or the runtime. What is heard is read from the mixer's own render: the
//! listener at the origin facing +z, its right ear +x, so a source to its right is heard on the right.

const std = @import("std");
const engine = @import("egg-9");
const asset_manager = @import("asset_manager");
const Mixer = @import("mixer").Mixer;
const AudioConfig = @import("config").AudioConfig;

const Manager = asset_manager.Manager(.{});
const fixtures = asset_manager.testing;
const SourceSet = engine.audio.SourceSet;
const Source = engine.audio.Source;
const testing = std.testing;

/// A mixer, a manager making its sounds in it, and a set holding them, over the manager's artifact root
/// with its sound `chirp`: every sample half of full scale.
const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    tmp: testing.TmpDir,
    mixer: Mixer,
    manager: Manager,
    assets: engine.AssetSet,

    fn init(self: *Fixture, options: AudioConfig) !void {
        self.arena = .init(testing.allocator);
        errdefer self.arena.deinit();
        self.tmp = testing.tmpDir(.{});
        errdefer self.tmp.cleanup();
        self.mixer = try .init(testing.allocator, options);
        errdefer self.mixer.deinit();
        self.manager = try .init(testing.allocator, testing.io, {}, self.mixer.audio(), try fixtures.makeArtifactRoot(self.arena.allocator(), &self.tmp));
        self.assets = .init(testing.allocator, self.manager.assets());
    }

    fn deinit(self: *Fixture) void {
        self.assets.deinit();
        self.manager.deinit();
        self.mixer.deinit();
        self.tmp.cleanup();
        self.arena.deinit();
    }

    /// The mixer's next 512 frames, its last frame's left and right: past the ramp of a voice just played
    /// or moved.
    fn hear(self: *Fixture) struct { left: f32, right: f32 } {
        var out: [512 * Mixer.channels]f32 = undefined;
        self.mixer.render(&out);
        return .{ .left = out[out.len - 2], .right = out[out.len - 1] };
    }
};

const looping_chirp: Source = .{ .sound = fixtures.chirp, .looping = true };

test "a source is heard from where it is placed, and moved once its move is flushed" {
    var fixture: Fixture = undefined;
    try fixture.init(.{});
    defer fixture.deinit();
    var sources: SourceSet = .init(testing.allocator, fixture.mixer.audio());
    defer sources.deinit();

    // Autoplayed at once, ten to the listener's right: on the right alone.
    const handle = try sources.add(&fixture.assets, looping_chirp, .{ .x = 10, .y = 0, .z = 0 });
    try testing.expect(fixture.mixer.audio().isPlaying(sources.voice(handle).?));
    const right = fixture.hear();
    try testing.expect(right.right > 0.01 and right.left < 1e-4);

    // Moved to its left: still heard where it was until the frame's moves are flushed.
    sources.setPosition(handle, .{ .x = -10, .y = 0, .z = 0 });
    try testing.expectEqual(engine.math.Vec3f{ .x = -10, .y = 0, .z = 0 }, sources.position(handle).?);
    const before = fixture.hear();
    try testing.expect(before.right > 0.01 and before.left < 1e-4);
    sources.flush();
    const left = fixture.hear();
    try testing.expect(left.left > 0.01 and left.right < 1e-4);
}

test "every source moved is flushed, however many batches they take" {
    var fixture: Fixture = undefined;
    try fixture.init(.{ .max_voices = 256 });
    defer fixture.deinit();
    var sources: SourceSet = .init(testing.allocator, fixture.mixer.audio());
    defer sources.deinit();
    var quiet = looping_chirp;
    quiet.volume = 0.01;
    var handles: [150]SourceSet.Handle = undefined;
    for (&handles) |*handle| handle.* = try sources.add(&fixture.assets, quiet, .{ .x = 10, .y = 0, .z = 0 });
    for (handles) |handle| sources.setPosition(handle, .{ .x = -10, .y = 0, .z = 0 });
    sources.flush();
    // A source left behind in a batch not sent would still be heard on the right.
    const heard = fixture.hear();
    try testing.expect(heard.left > 0.01 and heard.right < 1e-4);
}

test "a source not autoplayed plays when asked, from the start again, and stops when asked" {
    var fixture: Fixture = undefined;
    try fixture.init(.{});
    defer fixture.deinit();
    var sources: SourceSet = .init(testing.allocator, fixture.mixer.audio());
    defer sources.deinit();
    const audio = fixture.mixer.audio();
    var waiting = looping_chirp;
    waiting.autoplay = false;
    const handle = try sources.add(&fixture.assets, waiting, .{ .x = 0, .y = 0, .z = 0 });
    try testing.expectEqual(null, sources.voice(handle));
    try testing.expectEqual(0, fixture.hear().left);

    try sources.play(&fixture.assets, handle);
    const first = sources.voice(handle).?;
    try testing.expect(fixture.hear().left > 0.1);
    // Played again: the first voice ended, one voice playing.
    try sources.play(&fixture.assets, handle);
    try testing.expect(!audio.isPlaying(first));
    try testing.expect(audio.isPlaying(sources.voice(handle).?));
    const again = sources.voice(handle).?;
    try sources.stop(handle, .zero);
    try testing.expect(!audio.isPlaying(again));
    try testing.expectEqual(null, sources.voice(handle));
    try testing.expectEqual(0, fixture.hear().left);
}

test "a removed source's voice stops, and every voice of a set stops when it goes" {
    var fixture: Fixture = undefined;
    try fixture.init(.{});
    defer fixture.deinit();
    const audio = fixture.mixer.audio();
    var sources: SourceSet = .init(testing.allocator, audio);
    const removed = try sources.add(&fixture.assets, looping_chirp, .{ .x = 0, .y = 0, .z = 0 });
    const kept = try sources.add(&fixture.assets, looping_chirp, .{ .x = 0, .y = 0, .z = 0 });
    const removed_voice = sources.voice(removed).?;
    const kept_voice = sources.voice(kept).?;
    sources.remove(removed);
    try testing.expect(!audio.isPlaying(removed_voice));
    try testing.expect(audio.isPlaying(kept_voice));
    try testing.expectEqual(null, sources.voice(removed));
    sources.deinit();
    try testing.expect(!audio.isPlaying(kept_voice));
    try testing.expectEqual(0, fixture.hear().left);
}

test "a source heard unplaced is heard as it is, and stays unplaced when its entity moves" {
    var fixture: Fixture = undefined;
    try fixture.init(.{});
    defer fixture.deinit();
    var sources: SourceSet = .init(testing.allocator, fixture.mixer.audio());
    defer sources.deinit();
    const handle = try sources.add(&fixture.assets, looping_chirp, null);
    sources.setPosition(handle, .{ .x = 10, .y = 0, .z = 0 });
    sources.flush();
    try testing.expectEqual(null, sources.position(handle));
    // Half of full scale at the center, √½ to each side by the equal-power law.
    const heard = fixture.hear();
    try testing.expectApproxEqAbs(0.5 * @sqrt(0.5), heard.left, 1e-4);
    try testing.expectApproxEqAbs(heard.left, heard.right, 1e-6);
}

test "a set's sources play into the root of the view it is made with" {
    var fixture: Fixture = undefined;
    try fixture.init(.{});
    defer fixture.deinit();
    const audio = fixture.mixer.audio();
    const bus = try audio.createBus(.{});
    var sources: SourceSet = .init(testing.allocator, audio.viewAt(bus));
    defer sources.deinit();
    _ = try sources.add(&fixture.assets, looping_chirp, null);
    try testing.expect(fixture.hear().left > 0.1);
    try audio.setBusMuted(bus, true);
    try testing.expectEqual(0, fixture.hear().left);
}

test "a source's sound not loaded through the set it plays from is refused, and nothing is added" {
    var fixture: Fixture = undefined;
    try fixture.init(.{});
    defer fixture.deinit();
    var sources: SourceSet = .init(testing.allocator, fixture.mixer.audio());
    defer sources.deinit();
    var broken = looping_chirp;
    broken.sound = fixtures.cracked;
    const level = testing.log_level;
    testing.log_level = .err;
    defer testing.log_level = level;
    try testing.expectError(error.SoundClipLengthMismatch, sources.add(&fixture.assets, broken, null));
    try testing.expectEqual(0, sources.entries.count());
}

test "moves a full queue cannot take wait for the next frame, and fail nothing" {
    var fixture: Fixture = undefined;
    try fixture.init(.{ .command_capacity = 8 });
    defer fixture.deinit();
    const audio = fixture.mixer.audio();
    var sources: SourceSet = .init(testing.allocator, audio);
    defer sources.deinit();
    const handle = try sources.add(&fixture.assets, looping_chirp, .{ .x = 10, .y = 0, .z = 0 });
    _ = fixture.hear();

    // The queue filled by other calls before the frame's moves.
    sources.setPosition(handle, .{ .x = -10, .y = 0, .z = 0 });
    while (true) audio.setBusVolume(audio.master(), 1, .zero) catch break;
    {
        const level = testing.log_level;
        testing.log_level = .err;
        defer testing.log_level = level;
        sources.flush();
    }
    const kept = fixture.hear();
    try testing.expect(kept.right > 0.01 and kept.left < 1e-4);
    // The queue drained by that render, the next frame's flush sends the move kept.
    sources.flush();
    const moved = fixture.hear();
    try testing.expect(moved.left > 0.01 and moved.right < 1e-4);
}

test "a move to no finite point is dropped, the source heard where it was, and later moves still go" {
    var fixture: Fixture = undefined;
    try fixture.init(.{});
    defer fixture.deinit();
    var sources: SourceSet = .init(testing.allocator, fixture.mixer.audio());
    defer sources.deinit();
    const handle = try sources.add(&fixture.assets, looping_chirp, .{ .x = 10, .y = 0, .z = 0 });
    const other = try sources.add(&fixture.assets, looping_chirp, .{ .x = 10, .y = 0, .z = 0 });
    sources.setPosition(handle, .{ .x = std.math.nan(f32), .y = 0, .z = 0 });
    // Moved in the same frame: not refused with the bad one.
    sources.setPosition(other, .{ .x = -10, .y = 0, .z = 0 });
    {
        const level = testing.log_level;
        testing.log_level = .err;
        defer testing.log_level = level;
        sources.flush();
    }
    // One on each side, at one distance: as loud on the left as on the right.
    const heard = fixture.hear();
    try testing.expect(heard.left > 0.01);
    try testing.expectApproxEqAbs(heard.left, heard.right, 1e-4);
    sources.setPosition(handle, .{ .x = -10, .y = 0, .z = 0 });
    sources.flush();
    const both_left = fixture.hear();
    try testing.expect(both_left.left > 0.01 and both_left.right < 1e-4);
}

test "a source autoplayed with no voice free is added silent, and plays once asked with one free" {
    var fixture: Fixture = undefined;
    try fixture.init(.{ .max_voices = 1 });
    defer fixture.deinit();
    var sources: SourceSet = .init(testing.allocator, fixture.mixer.audio());
    defer sources.deinit();
    const first = try sources.add(&fixture.assets, looping_chirp, null);
    const second = blk: {
        const level = testing.log_level;
        testing.log_level = .err;
        defer testing.log_level = level;
        break :blk try sources.add(&fixture.assets, looping_chirp, null);
    };
    try testing.expectEqual(null, sources.voice(second));
    // Its slot comes back once the audio thread has ended it and the frame collected that.
    sources.remove(first);
    _ = fixture.hear();
    fixture.mixer.pump();
    try sources.play(&fixture.assets, second);
    try testing.expect(fixture.mixer.audio().isPlaying(sources.voice(second).?));
}

test "after a reload, a source playing a sound it replaced plays again from the new one; the rest are left" {
    var fixture: Fixture = undefined;
    try fixture.init(.{});
    defer fixture.deinit();
    const audio = fixture.mixer.audio();
    var sources: SourceSet = .init(testing.allocator, audio);
    defer sources.deinit();
    const ambience = try sources.add(&fixture.assets, looping_chirp, null);
    const blip = try sources.add(&fixture.assets, .{ .sound = fixtures.chirp }, null);
    var waiting = looping_chirp;
    waiting.autoplay = false;
    const idle = try sources.add(&fixture.assets, waiting, null);
    const before = sources.voice(ambience).?;
    // The one-shot runs out, a tenth of a second of the mixer's 48 kHz, and the frame's flush forgets it.
    var out: [6000 * Mixer.channels]f32 = undefined;
    fixture.mixer.render(&out);
    fixture.mixer.pump();
    sources.flush();
    try testing.expectEqual(null, sources.voice(blip));
    // Nothing reloaded: nothing changes.
    sources.refreshSounds(&fixture.assets);
    try testing.expectEqual(before, sources.voice(ambience).?);

    // A build makes the sound stereo: the reload destroys the old one, stopping the voice playing it.
    const arena = fixture.arena.allocator();
    try fixtures.rebuildArtifactRoot(arena, &fixture.tmp, "next", fixtures.scene_bytes, fixtures.tilemap_bytes);
    try fixtures.writeSound(arena, &fixture.tmp, "next/sounds", "chirp", 2, 8000, &fixtures.chirp_stereo_samples);
    try testing.expectEqual(1, try fixture.manager.reloadChanged());
    try testing.expect(!audio.isPlaying(before));
    sources.refreshSounds(&fixture.assets);
    const after = sources.voice(ambience).?;
    try testing.expect(audio.isPlaying(after));
    // Heard as the new sound: a quarter of full scale in each channel, by balance at the center.
    const heard = fixture.hear();
    try testing.expectApproxEqAbs(0.25, heard.left, 1e-4);
    // The one-shot that had ended, and the source never played, stay silent.
    try testing.expectEqual(null, sources.voice(blip));
    try testing.expectEqual(null, sources.voice(idle));
}

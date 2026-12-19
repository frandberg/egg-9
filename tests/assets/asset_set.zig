//! The engine's asset ownership and scene format against the runtime's real asset manager, headless:
//! `engine.AssetSet` over a `Manager(.{})`'s `Assets`, and `engine.scene` reading what it loads — the
//! pipeline's baked sounds among them, made in a real mixer rendered with no output.
//!
//! **A test that crosses modules, so it lives here** (root `CLAUDE.md`, Testing and Structure), not in
//! the runtime's own test root, whose tests must not import the engine — a module the runtime never
//! names. The manager is reached through a test-only module rooted at its file
//! (`build/internal/modules.zig`), and its artifact root through `Manager.testing`.

const std = @import("std");
const engine = @import("egg-9");
const asset_manager = @import("asset_manager");
const pipeline_fixtures = @import("fixtures");
const Mixer = @import("mixer").Mixer;

const Manager = asset_manager.Manager;
const fixtures = asset_manager.testing;
const makeArtifactRoot = fixtures.makeArtifactRoot;
const demo = fixtures.demo;
const ground = fixtures.ground;
const asset = engine.asset;

const testing = std.testing;

test "what the manager hands back is what Store.parse reads, and the store outlives the bytes" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();

    try manager.loadScene(demo);
    try manager.wait(.{ .scene = demo });
    const Authored = struct { health: struct { hp: u8 } };
    var level = try engine.scene.storage.Store(Authored, void, .scene2d).parse(testing.allocator, manager.sceneBytes(demo).?, null);
    defer level.deinit();
    manager.unload(.{ .scene = demo });

    // `parse` copied what it needed, so the store outlives the bytes.
    try testing.expectEqual(null, manager.sceneBytes(demo));
    try testing.expectEqual(@as(usize, 1), level.count());
    try testing.expectEqual(@as(u8, 7), level.all(.health).values[0].hp);
}

test "a scene breaking a scene's rules is refused by name: an entity untagged, one placed nowhere, a light on the screen, a 3D scene" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();

    const level = testing.log_level;
    testing.log_level = .err;
    defer testing.log_level = level;
    try testing.expectError(error.EntityUntagged, engine.scene2d.load(testing.allocator, manager.assets(), fixtures.demo));
    try testing.expectError(error.EntityUntransformed, engine.scene2d.load(testing.allocator, manager.assets(), fixtures.nowhere));
    try testing.expectError(error.ScreenEntityNotDrawable, engine.scene2d.load(testing.allocator, manager.assets(), fixtures.lit_hud));
    try testing.expectError(error.SourceVolumeOutOfRange, engine.scene2d.load(testing.allocator, manager.assets(), fixtures.shrill));
    // Logged at `.warn`, as bad input: a 3D scene is a file a 2D load is handed by mistake.
    try testing.expectError(error.SceneOfAnotherKind, engine.scene2d.load(testing.allocator, manager.assets(), fixtures.deep));
}

test "a scene's kind is read from its file: a 2D scene's and a 3D scene's, each by the format it names" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();

    try testing.expectEqual(asset.scene.Format.scene2d, try engine.scene.loadFormat(testing.allocator, manager.assets(), demo));
    try testing.expectEqual(asset.scene.Format.scene3d, try engine.scene.loadFormat(testing.allocator, manager.assets(), fixtures.deep));
    // Unloaded on the way out: nothing is left loaded for the next load to find.
    try testing.expectEqual(null, manager.sceneBytes(fixtures.deep));
}

test "a scene loads with each prefab instance made whole, its own components kept, and every file but what it uses unloaded" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();

    var level = try engine.scene2d.load(testing.allocator, manager.assets(), fixtures.placed);
    defer level.deinit();

    const first = try asset.EntityUuid.parse("00000000-0000-4000-8000-000000000011");
    const second = try asset.EntityUuid.parse("00000000-0000-4000-8000-000000000012");
    const plain = level.entity(first).?;
    const overriding = level.entity(second).?;
    // Everything the prefab has, on the one that overrides nothing.
    try testing.expectEqual(@as(f32, 2), plain.light.?.intensity);
    try testing.expect(plain.tilemap_collider.?.map.eql(ground));
    // Its own light kept on the other, the collider still the prefab's.
    try testing.expectEqual(@as(f32, 5), overriding.light.?.intensity);
    try testing.expect(overriding.tilemap_collider.?.map.eql(ground));
    // Both still say what they are instances of.
    try testing.expect(plain.prefab.?.eql(fixtures.coin));
    // The files are gone once read: what a world spawns from is the scene, not them
    // (`tests/world/world2d.zig` spawns this one).
    try testing.expectEqual(null, manager.sceneBytes(fixtures.placed));
    try testing.expectEqual(null, manager.prefabBytes(fixtures.coin));
}

test "a scene loads with a nested prefab's entities under its instance, each file's override applied, and every file unloaded" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try fixtures.makeNestedArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();

    var level = try engine.scene2d.load(testing.allocator, manager.assets(), fixtures.lamps);
    defer level.deinit();
    // The lamp, its torch and the torch's flame; the scene's override entry is not an entity.
    try testing.expectEqual(@as(usize, 3), level.count());
    const lamp = try asset.EntityUuid.parse("00000000-0000-4000-8000-000000000021");
    // Found as a game finds them, through each instance and the prefab entity, checked.
    const torch = try engine.scene2d.findInstanceEntity(&level, lamp, .{ .prefab = fixtures.lamp, .uuid = try asset.PrefabEntityUuid.parse("00000000-0000-4000-8000-0000000000e1") });
    const flame = try engine.scene2d.findInstanceEntity(&level, torch, .{ .prefab = fixtures.torch, .uuid = try asset.PrefabEntityUuid.parse("00000000-0000-4000-8000-0000000000f1") });
    try testing.expect(level.get(torch, .parent).?.eql(lamp));
    try testing.expect(level.get(torch, .prefab).?.eql(fixtures.torch));
    try testing.expect(level.has(torch, .shape));
    try testing.expect(level.get(flame, .parent).?.eql(torch));
    // The scene's override, whole: its color and its intensity over the lamp's 5 and the torch's 2.
    const light = level.get(flame, .light).?;
    try testing.expectEqual(@as(f32, 7), light.intensity);
    try testing.expectEqual(@as(f32, 0), light.color.g);
    try testing.expectEqual(null, manager.prefabBytes(fixtures.lamp));
    try testing.expectEqual(null, manager.prefabBytes(fixtures.torch));
    try testing.expectEqual(null, manager.sceneBytes(fixtures.lamps));
}

test "two sets share a map: it outlives the set that goes first, and goes with the other" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();

    // The editor's set, and a game's it hosts. The game's asks twice — one reference all the same.
    var editors: engine.AssetSet = .init(testing.allocator, manager.assets());
    defer editors.deinit();
    var games: engine.AssetSet = .init(testing.allocator, manager.assets());
    const map = try editors.loadTilemap(ground);
    _ = try games.loadTilemap(ground);
    try testing.expectEqual(map, try games.loadTilemap(ground));
    try testing.expect(games.holds(.{ .tilemap = ground }));

    games.deinit();
    try testing.expectEqual(map, manager.tilemap(ground).?);
    try testing.expect(editors.holds(.{ .tilemap = ground }));

    // A set holds its own references, not whatever is loaded: one that never asked holds nothing,
    // with the map resident all along — which a `holds` that asked the manager would get wrong.
    var bystander: engine.AssetSet = .init(testing.allocator, manager.assets());
    defer bystander.deinit();
    try testing.expect(!bystander.holds(.{ .tilemap = ground }));
}

test "a set loads a rig and a clip of it headless, answers for them, and gives both back" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();

    var set: engine.AssetSet = .init(testing.allocator, manager.assets());
    try testing.expectEqual(null, set.rig(fixtures.knight));
    const rig = try set.loadRig(fixtures.knight);
    const clip = try set.loadRigClip(fixtures.knight_swing);
    // Asked again, one reference all the same.
    try testing.expectEqual(rig, try set.loadRig(fixtures.knight));
    try testing.expectEqual(rig, set.rig(fixtures.knight).?);
    try testing.expectEqual(clip, set.rigClip(fixtures.knight_swing).?);
    // What the build checks is what the loaded pair agrees on.
    try testing.expectEqual(null, clip.checkAgainst(rig.*));
    set.deinit();
    try testing.expectEqual(null, manager.rig(fixtures.knight));
    try testing.expectEqual(null, manager.rigClip(fixtures.knight_swing));
}

test "a set's getters answer for what it holds, not for what is loaded" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();

    var other: engine.AssetSet = .init(testing.allocator, manager.assets());
    defer other.deinit();
    _ = try other.loadTilemap(ground);
    var mine: engine.AssetSet = .init(testing.allocator, manager.assets());
    defer mine.deinit();
    // Loaded, by someone else: not this set's to rely on.
    try testing.expect(manager.tilemap(ground) != null);
    try testing.expectEqual(null, mine.tilemap(ground));
    _ = try mine.loadTilemap(ground);
    try testing.expect(mine.tilemap(ground) != null);
}

test "a load that fails takes no reference, so the set gives back none" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();

    // Another owner's reference, which this set's failed loads must never give back.
    try manager.loadTilemap(ground);
    defer manager.unload(.{ .tilemap = ground });
    try manager.wait(.{ .tilemap = ground });
    var set: engine.AssetSet = .init(testing.allocator, manager.assets());
    const unknown: asset.TilemapHandle = .fromInt(0x00000000_0000_4000_8000_000000000099);
    try testing.expectError(error.AssetNotFound, set.loadTilemap(unknown));
    try testing.expectError(error.AssetNeedsGpu, set.loadTexture(.fromInt(0x00000000_0000_4000_8000_000000000011)));
    try testing.expect(!set.holds(.{ .tilemap = unknown }));
    set.deinit();
    try testing.expect(manager.tilemap(ground) != null);
}

test "without audio, a sound is refused at its start by name and not held" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();

    var set: engine.AssetSet = .init(testing.allocator, manager.assets());
    defer set.deinit();
    try testing.expectError(error.AssetNeedsAudio, set.start(.{ .sound = fixtures.chirp }));
    try testing.expect(!set.holds(.{ .sound = fixtures.chirp }));
    try testing.expectError(error.AssetNeedsAudio, set.loadSound(fixtures.chirp));
}

test "the pipeline's baked sounds load through the real manager into a real mixer, and play as baked" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    // The fixtures' manifest names its artifacts where the build put them, so a copy of it anywhere is a root.
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "manifest.json", .data = try std.Io.Dir.cwd().readFileAlloc(testing.io, pipeline_fixtures.manifest, arena, .limited(1 << 20)) });
    var mixer: Mixer = try .init(testing.allocator, .{});
    defer mixer.deinit();
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, mixer.audio(), try std.fs.path.join(arena, &.{ ".zig-cache", "tmp", &tmp.sub_path }));
    defer manager.deinit();
    var set: engine.AssetSet = .init(testing.allocator, manager.assets());
    defer set.deinit();

    // `blip.wav`: 1000 mono frames at 22.05 kHz.
    const blip = try set.loadSound(engine.asset.SoundHandle.fromInt(0x4b1e9d3a_7c25_4f86_b0a4_93d2e5f6a718));
    try testing.expectEqual(1, blip.channels);
    try testing.expectEqual(1000 * std.time.ns_per_s / 22_050, blip.duration.toNanoseconds());
    // `tone.ogg`: 4410 stereo frames at 44.1 kHz of a sine at 12000 of full scale, the right channel the
    // left's negative — kept apart by the mixer, which plays a stereo voice at its center as it is.
    const tone_handle: asset.SoundHandle = .fromInt(0xd07c3a51_2e8b_4c94_a6f1_58b9e0c2d4a3);
    const tone = try set.loadSound(tone_handle);
    try testing.expectEqual(2, tone.channels);
    try testing.expectEqual(std.Io.Duration.fromMilliseconds(100), tone.duration);
    try testing.expectEqual(tone.handle, set.sound(tone_handle).?.handle);
    _ = try mixer.audio().play(.{ .sound = tone.handle });
    var out: [1024 * Mixer.channels]f32 = undefined;
    mixer.render(&out);
    var loudest: f32 = 0;
    for (0..out.len / 2) |frame| {
        try testing.expectApproxEqAbs(-out[2 * frame], out[2 * frame + 1], 0.02);
        loudest = @max(loudest, @abs(out[2 * frame]));
    }
    try testing.expect(loudest > 0.3 and loudest < 12_600.0 / 32_768.0);
}

test "a load the wait reports failed gives back the set's own reference, and only that" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();
    try tmp.dir.deleteFile(testing.io, "tilemaps/ground.json");
    const level = testing.log_level;
    testing.log_level = .err;
    defer testing.log_level = level;

    // Another owner holds the failed load; the set's load takes a second reference, and its wait fails.
    try manager.loadTilemap(ground);
    var set: engine.AssetSet = .init(testing.allocator, manager.assets());
    try testing.expectError(error.FileNotFound, set.loadTilemap(ground));
    try testing.expect(!set.holds(.{ .tilemap = ground }));
    set.deinit();
    // The other owner's reference is still there, and the last.
    try testing.expectError(error.FileNotFound, manager.status(.{ .tilemap = ground }));
    manager.unload(.{ .tilemap = ground });
    try testing.expectError(error.AssetNotLoaded, manager.status(.{ .tilemap = ground }));
}

test "what a scene draws over is each tilemap's whole grid and each shape, and a sprite that cannot be drawn is left out" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();
    var set: engine.AssetSet = .init(testing.allocator, manager.assets());
    defer set.deinit();

    var level: engine.scene2d.Scene2D = .init(testing.allocator);
    defer level.deinit();
    {
        var placed = try engine.scene.Hierarchy(engine.scene2d.Scene2D).build(testing.allocator, &level, .fail);
        defer placed.deinit();
        try testing.expect((try engine.scene2d.measureDrawnBounds(&level, &placed, &set)).isEmpty());
    }
    // The two-cell ground, its first cell's center at (3, 1): cells 1 wide, from x = 2.5 to 4.5.
    try level.put(try .parse("00000000-0000-4000-8000-000000000021"), .{
        .transform = .{ .position = .{ .x = 3, .y = 1, .z = 0 } },
        .tilemap = .{ .map = ground },
    });
    // The same map at twice the size: cells 2 wide, centered at x = -10 and -8 — placed there by its
    // parent, an empty entity at (-13, 0), so the bounds are where the hierarchy puts it, not its
    // transform's (3, 0) from the world's origin.
    try level.put(try .parse("00000000-0000-4000-8000-000000000024"), .{
        .transform = .{ .position = .{ .x = -13, .y = 0, .z = 0 } },
    });
    try level.put(try .parse("00000000-0000-4000-8000-000000000022"), .{
        .parent = try .parse("00000000-0000-4000-8000-000000000024"),
        .transform = .{ .position = .{ .x = 3, .y = 0, .z = 0 }, .scale = .{ .x = 2, .y = 2 } },
        .tilemap = .{ .map = ground },
    });
    // A sprite a headless manager cannot draw — its atlas needs a GPU — far outside the rest.
    try level.put(try .parse("00000000-0000-4000-8000-000000000023"), .{
        .transform = .{ .position = .{ .x = 100, .y = 100, .z = 0 } },
        .sprite = .{ .source = .{ .atlas_sprite = .{ .atlas = .fromInt(0x00000000_0000_4000_8000_0000000000a1), .name = try .fromText("ground") } } },
    });

    // A circle of radius 1 at (6, 0), past the ground's right end: x to 7. And a rectangle 2 by 1 turned
    // a quarter at (0, -3): 1 wide and 2 tall once turned, y down to -4 — -3.5, were it left unturned.
    try level.put(try .parse("00000000-0000-4000-8000-000000000025"), .{
        .transform = .{ .position = .{ .x = 6, .y = 0, .z = 0 } },
        .shape = .{ .kind = .{ .circle = .{ .radius = 1 } } },
    });
    try level.put(try .parse("00000000-0000-4000-8000-000000000026"), .{
        .transform = .{ .position = .{ .x = 0, .y = -3, .z = 0 }, .rotation = std.math.pi / 2.0 },
        .shape = .{ .kind = .{ .rectangle = .{ .size = .{ .x = 2, .y = 1 } } }, .outline = .{} },
    });

    var placed = try engine.scene.Hierarchy(engine.scene2d.Scene2D).build(testing.allocator, &level, .fail);
    defer placed.deinit();
    const bounds = try engine.scene2d.measureDrawnBounds(&level, &placed, &set);
    try testing.expectEqual(@as(f32, -11), bounds.min.x);
    try testing.expectApproxEqAbs(@as(f32, -4), bounds.min.y, 1e-6);
    try testing.expectEqual(engine.math.Vec2f{ .x = 7, .y = 1.5 }, bounds.max);
}

test "a scene requested without blocking is ready once its prefabs and what its entities name are, and holds them until it goes" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();

    var load = try engine.scene2d.SceneLoad.start(testing.allocator, manager.assets(), null, fixtures.placed);
    const level = while (true) {
        if (try load.poll()) |level| break level;
    };
    // Made whole as `scene2d.load` makes it.
    const plain = level.entity(try asset.EntityUuid.parse("00000000-0000-4000-8000-000000000011")).?;
    try testing.expectEqual(@as(f32, 2), plain.light.?.intensity);
    // What the coin's collider names is loaded and ready, for a world to take its own reference to.
    try testing.expectEqual(.ready, try manager.status(.{ .tilemap = ground }));
    // Asked again, the same scene, with nothing more to do.
    try testing.expectEqual(level, (try load.poll()).?);
    load.deinit();
    try testing.expectError(error.AssetNotLoaded, manager.status(.{ .tilemap = ground }));
    try testing.expectEqual(null, manager.sceneBytes(fixtures.placed));
}

test "a scene requested without blocking loads its sources' sounds for a world with audio, and none for one without" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);

    // An app declaring no audio: its manager has none, and the scene loads silent, never refused.
    {
        var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
        defer manager.deinit();
        var load = try engine.scene2d.SceneLoad.start(testing.allocator, manager.assets(), null, fixtures.chiming);
        defer load.deinit();
        const level = while (true) {
            if (try load.poll()) |level| break level;
        };
        try testing.expect(level.entity(try asset.EntityUuid.parse("00000000-0000-4000-8000-000000000051")).?.source != null);
        try testing.expect(!load.assets.holds(.{ .sound = fixtures.chirp }));
    }
    // With audio, the sound is ready for the world's own reference.
    var mixer: Mixer = try .init(testing.allocator, .{});
    defer mixer.deinit();
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, mixer.audio(), root);
    defer manager.deinit();
    var load = try engine.scene2d.SceneLoad.start(testing.allocator, manager.assets(), mixer.audio(), fixtures.chiming);
    defer load.deinit();
    while (try load.poll() == null) {}
    try testing.expect(manager.sound(fixtures.chirp) != null);
}

test "a scene requested without blocking reads a nested prefab once the prefab nesting it is read" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try fixtures.makeNestedArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();

    var load = try engine.scene2d.SceneLoad.start(testing.allocator, manager.assets(), null, fixtures.lamps);
    defer load.deinit();
    const level = while (true) {
        if (try load.poll()) |level| break level;
    };
    // The lamp, its torch and the torch's flame, the scene's override over both prefabs'.
    try testing.expectEqual(@as(usize, 3), level.count());
    var lights = level.constQuery(&.{.light});
    try testing.expectEqual(@as(f32, 7), lights.next().?.light.intensity);
}

test "a scene requested without blocking fails its poll with a prefab's or an asset's own error" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const level = testing.log_level;
    testing.log_level = .err;
    defer testing.log_level = level;
    for ([_][]const u8{ "prefabs/coin.json", "tilemaps/ground.json" }) |missing| {
        var tmp = testing.tmpDir(.{});
        defer tmp.cleanup();
        const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
        try tmp.dir.deleteFile(testing.io, missing);
        var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
        defer manager.deinit();

        var load = try engine.scene2d.SceneLoad.start(testing.allocator, manager.assets(), null, fixtures.placed);
        defer load.deinit();
        const failed = while (true) {
            if (load.poll()) |ready| {
                if (ready != null) return error.TestExpectedError;
            } else |err| break err;
        };
        try testing.expectEqual(error.FileNotFound, failed);
    }
}

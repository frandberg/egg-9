//! The asset manager against a real artifact root on disk, headless.
//!
//! `Manager(.{})` has no GPU, which is what makes it testable at all: every operation that does not
//! upload works without one, and the paths here are those — scenes, prefabs, tilemaps, rigs and rig clips, their
//! counting and `unload`, a reload, another root, the manifest itself — and a texture's, an atlas's
//! and a font's refusal without a GPU. Sounds are made in a real mixer, rendered here with no output. The manifest is written with `asset.Manifest`'s own `write`, from a parsed registry,
//! so this test cannot drift from either format.

const std = @import("std");
const asset = @import("asset");
const Manager = @import("manager.zig").Manager;
const Mixer = @import("mixer").Mixer;
const fixtures = @import("testing.zig");
const makeArtifactRoot = fixtures.makeArtifactRoot;
const scene_bytes = fixtures.scene_bytes;
const demo = fixtures.demo;
const ground = fixtures.ground;
const coin = fixtures.coin;
const chirp = fixtures.chirp;

const testing = std.testing;

/// An `Io` that runs a load's work within the `load*` call: what a single-threaded program has, and
/// what a test whose allocator is not thread-safe — a `FailingAllocator` — needs. Needs no `deinit`.
var single_threaded: std.Io.Threaded = .init_single_threaded;

test "a scene asset is read on load, and resident until its last unload" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();

    // Access never loads.
    try testing.expectEqual(null, manager.sceneBytes(demo));

    try manager.loadScene(demo);
    try manager.wait(.{ .scene = demo });
    try testing.expectEqualStrings(scene_bytes, manager.sceneBytes(demo).?);

    // A second load is a second reference to the same bytes, not a second read into a second buffer.
    const first = manager.sceneBytes(demo).?.ptr;
    try manager.loadScene(demo);
    try manager.wait(.{ .scene = demo });
    try testing.expectEqual(first, manager.sceneBytes(demo).?.ptr);

    // One unload gives back one reference; the other load still holds the bytes, and the last frees
    // them. That what the loader hands back is what `Scene.parse` reads is the engine's half, in
    // `tests/assets/asset_set.zig`.
    manager.unload(.{ .scene = demo });
    try testing.expectEqual(first, manager.sceneBytes(demo).?.ptr);
    manager.unload(.{ .scene = demo });
    try testing.expectEqual(null, manager.sceneBytes(demo));
}

test "a prefab asset is read on load as its file's bytes, and resident until its last unload" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();

    try testing.expectEqual(null, manager.prefabBytes(coin));
    try manager.loadPrefab(coin);
    try manager.wait(.{ .prefab = coin });
    try manager.loadPrefab(coin);
    try manager.wait(.{ .prefab = coin });
    try testing.expectEqualStrings(fixtures.prefab_bytes, manager.prefabBytes(coin).?);
    // Its own kind, with both loaded: the prefab's uuid asked as a scene reads nothing, and so does the
    // scene's asked as a prefab. (A scene that is not loaded would read nothing whatever the keying.)
    try manager.loadScene(demo);
    defer manager.unload(.{ .scene = demo });
    try manager.wait(.{ .scene = demo });
    try testing.expectEqual(null, manager.sceneBytes(.fromInt(coin.value)));
    try testing.expectEqual(null, manager.prefabBytes(.fromInt(demo.value)));
    try testing.expectEqualStrings(fixtures.scene_bytes, manager.sceneBytes(demo).?);
    manager.unload(.{ .prefab = coin });
    try testing.expectEqualStrings(fixtures.prefab_bytes, manager.prefabBytes(coin).?);
    manager.unload(.{ .prefab = coin });
    try testing.expectEqual(null, manager.prefabBytes(coin));
}

test "an animator asset is read on load as its file's bytes, without a GPU, and resident until its last unload" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();

    try testing.expectEqual(null, manager.animatorBytes(fixtures.spinner));
    try manager.loadAnimator(fixtures.spinner);
    try manager.wait(.{ .animator = fixtures.spinner });
    try manager.loadAnimator(fixtures.spinner);
    try manager.wait(.{ .animator = fixtures.spinner });
    try testing.expectEqualStrings(fixtures.animator_bytes, manager.animatorBytes(fixtures.spinner).?);
    manager.unload(.{ .animator = fixtures.spinner });
    try testing.expectEqualStrings(fixtures.animator_bytes, manager.animatorBytes(fixtures.spinner).?);
    manager.unload(.{ .animator = fixtures.spinner });
    try testing.expectEqual(null, manager.animatorBytes(fixtures.spinner));
}

test "a scene the manifest does not name is not found" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();

    const unknown: asset.SceneHandle = .fromInt(0x00000000_0000_4000_8000_000000000099);
    try testing.expectError(error.AssetNotFound, manager.loadScene(unknown));
    try testing.expectEqual(null, manager.sceneBytes(unknown));
}

test "without a GPU, texture, atlas, font and mesh loads fail by name and nothing is resident" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();
    const assets = manager.assets();

    // Through the one `Assets` type every config shares: an error at the load, not a compile error.
    const texture: asset.TextureHandle = .fromInt(0x00000000_0000_4000_8000_000000000011);
    const atlas: asset.AtlasHandle = .fromInt(0x00000000_0000_4000_8000_000000000012);
    const font: asset.FontHandle = .fromInt(0x00000000_0000_4000_8000_000000000013);
    const mesh: asset.MeshHandle = .fromInt(0x00000000_0000_4000_8000_000000000014);
    try testing.expectError(error.AssetNeedsGpu, assets.loadTexture(texture));
    try testing.expectError(error.AssetNeedsGpu, assets.loadAtlas(atlas));
    try testing.expectError(error.AssetNeedsGpu, assets.loadFont(font));
    try testing.expectError(error.AssetNeedsGpu, assets.loadMesh(mesh));
    // Refused at once, so nothing is loaded to wait for.
    try testing.expectError(error.AssetNotLoaded, assets.wait(.{ .atlas = atlas }));
    try testing.expectError(error.AssetNotLoaded, assets.status(.{ .font = font }));
    try testing.expectError(error.AssetNotLoaded, assets.wait(.{ .mesh = mesh }));
    try testing.expectEqual(null, assets.texture(texture));
    try testing.expect(assets.atlas(atlas) == null);
    try testing.expect(assets.font(font) == null);
    try testing.expect(assets.mesh(mesh) == null);
    // A kind with no upload is waited for as with a GPU.
    try assets.loadTilemap(ground);
    defer assets.unload(.{ .tilemap = ground });
    try assets.wait(.{ .tilemap = ground });
    try testing.expectEqual(.ready, try assets.status(.{ .tilemap = ground }));
}

test "a collision mesh is read without a GPU and handed out in place, refused by name when broken, freed at its last unload" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();
    const assets = manager.assets();
    const slab: asset.CollisionMeshHandle = try .parse("c3d4e5f6-a7b8-4c9d-8e0f-2a3b4c5d6e7f");
    const warped: asset.CollisionMeshHandle = try .parse("d4e5f6a7-b8c9-4d0e-9f1a-3b4c5d6e7f80");

    try testing.expect(assets.collisionMesh(slab) == null);
    try assets.loadCollisionMesh(slab);
    try assets.wait(.{ .collision_mesh = slab });
    const loaded = assets.collisionMesh(slab).?;
    try testing.expectEqualSlices([3]f32, fixtures.slab_parts.positions, loaded.parts.positions);
    try testing.expectEqualSlices([3]u32, fixtures.slab_parts.triangles, loaded.parts.triangles);
    try testing.expectEqualSlices(asset.CollisionMeshLayout.Node, fixtures.slab_parts.nodes, loaded.parts.nodes);
    try testing.expectEqualSlices(u8, fixtures.slab_parts.edges, loaded.parts.edges);
    try testing.expectEqual(@as(u32, 2), loaded.layout.triangle_count);
    assets.unload(.{ .collision_mesh = slab });
    try testing.expect(assets.collisionMesh(slab) == null);

    // Checked before it is handed out: the format's own error, and nothing to hand.
    try assets.loadCollisionMesh(warped);
    defer assets.unload(.{ .collision_mesh = warped });
    const level = testing.log_level;
    testing.log_level = .err;
    defer testing.log_level = level;
    try testing.expectError(error.CollisionMeshIndexOutOfRange, assets.wait(.{ .collision_mesh = warped }));
    try testing.expect(assets.collisionMesh(warped) == null);
}

const quad: asset.MeshHandle = .fromInt(0xe5f6a7b8_c9d0_4e1f_8a2b_4c5d6e7f8091);
const torn: asset.MeshHandle = .fromInt(0xf6a7b8c9_d0e1_4f2a_9b3c_5d6e7f8091a2);

test "a mesh's triangles are read without a GPU, counted apart from the mesh, refused by name, and hold another root back" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();
    const assets = manager.assets();

    try testing.expect(assets.meshTriangles(quad) == null);
    try assets.loadMeshTriangles(quad);
    const read = assets.meshTriangles(quad).?;
    try testing.expectEqual(fixtures.quad_positions.len, read.positions.len);
    for (fixtures.quad_positions, read.positions) |want, have| try testing.expectEqual(want, [3]f32{ have.x, have.y, have.z });
    try testing.expectEqualSlices(u32, fixtures.quad_indices, read.indices);
    try testing.expectEqual(@as(usize, 1), read.submeshes.len);
    try testing.expectEqual(@as(u32, 6), read.submeshes[0].index_count);
    try testing.expectEqual(@as(f32, 1), read.bounds.max.x);
    // A mesh's own load does not count them, nor theirs it: the mesh is not loaded at all here.
    try testing.expectError(error.AssetNotLoaded, assets.status(.{ .mesh = quad }));

    // Counted: a second owner keeps them past the first's unload, and holds the root back meanwhile.
    try assets.loadMeshTriangles(quad);
    assets.unloadMeshTriangles(quad);
    try testing.expect(assets.meshTriangles(quad) != null);
    try testing.expectError(error.AssetsStillLoaded, assets.openRoot(root));
    assets.unloadMeshTriangles(quad);
    try testing.expect(assets.meshTriangles(quad) == null);
    try assets.openRoot(root);

    // A mesh cut into clusters: its buffer holds their vertices after its indices, and its full level is
    // its own triangles.
    const chunked: asset.MeshHandle = .fromInt(0x0a7b8c9d_e1f2_4a3b_8c4d_6e7f8091a2b3);
    try assets.loadMeshTriangles(chunked);
    const cut = assets.meshTriangles(chunked).?;
    const level = cut.submeshes[0];
    try testing.expectEqualSlices(u32, fixtures.quad_indices, cut.indices[level.first_index..][0..level.index_count]);
    assets.unloadMeshTriangles(chunked);

    // Refused at the load, taking nothing: the format's own error, and a handle the manifest lacks.
    const log_level = testing.log_level;
    testing.log_level = .err;
    defer testing.log_level = log_level;
    try testing.expectError(error.MeshIndexOutOfRange, assets.loadMeshTriangles(torn));
    try testing.expect(assets.meshTriangles(torn) == null);
    try testing.expectError(error.AssetNotFound, assets.loadMeshTriangles(.fromInt(0x00000000_0000_4000_8000_0000000000ff)));
    try assets.openRoot(root);
}

test "out of memory, a mesh's triangles are refused and leave nothing behind" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var fail_index: usize = 0;
    while (true) : (fail_index += 1) {
        var failing = testing.FailingAllocator.init(testing.allocator, .{});
        var manager = try Manager(.{}).init(failing.allocator(), single_threaded.io(), {}, null, root);
        defer manager.deinit();
        failing.fail_index = failing.alloc_index + fail_index;
        if (manager.loadMeshTriangles(quad)) |_| {
            try testing.expect(!failing.has_induced_failure);
            try testing.expect(manager.meshTriangles(quad) != null);
            break;
        } else |err| {
            try testing.expectEqual(error.OutOfMemory, err);
            try testing.expect(manager.meshTriangles(quad) == null);
        }
    }
}

test "a reload reads a mesh's triangles again when a build changed its files, and keeps them when not" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try makeArtifactRoot(arena, &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();
    try manager.loadMeshTriangles(quad);
    defer manager.unloadMeshTriangles(quad);
    const before = manager.meshTriangles(quad).?.positions.ptr;

    // Moved, the same bytes: kept.
    try fixtures.rebuildArtifactRoot(arena, &tmp, "next", scene_bytes, fixtures.tilemap_bytes);
    try fixtures.writeMesh(arena, &tmp, "next/meshes", "quad", fixtures.quad_positions, fixtures.quad_indices, null);
    try testing.expectEqual(0, try manager.reloadChanged());
    try testing.expectEqual(before, manager.meshTriangles(quad).?.positions.ptr);

    // Only its buffer changed in the next build — the square's corners in another order, its layout the
    // same bytes: read again, the revision moving.
    const turned: []const [3]f32 = &.{ .{ 1, 0, 0 }, .{ 1, 1, 0 }, .{ 0, 1, 0 }, .{ 0, 0, 0 } };
    try fixtures.rebuildArtifactRoot(arena, &tmp, "again", scene_bytes, fixtures.tilemap_bytes);
    try fixtures.writeMesh(arena, &tmp, "again/meshes", "quad", turned, fixtures.quad_indices, null);
    try testing.expectEqual(1, try manager.reloadChanged());
    try testing.expectEqual(1, manager.revision);
    try testing.expectEqual(@as(f32, 1), manager.meshTriangles(quad).?.positions[0].x);
}

test "a load that fails is reported to every owner, held until the last unload, and tried again after" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();
    try tmp.dir.deleteFile(testing.io, "scenes/demo.json");

    {
        // A file that cannot be read is a warning.
        const level = testing.log_level;
        testing.log_level = .err;
        defer testing.log_level = level;
        // Started: the reference is taken, and the failure is the load's to report — once its work,
        // which logs it, has run.
        try manager.loadScene(demo);
        try manager.loadScene(demo);
        try testing.expectError(error.FileNotFound, manager.wait(.{ .scene = demo }));
    }
    try testing.expectError(error.FileNotFound, manager.status(.{ .scene = demo }));
    try testing.expectEqual(null, manager.sceneBytes(demo));

    // The first owner gone, the second still sees the failure: not a second read that could succeed
    // under it.
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "scenes/demo.json", .data = scene_bytes });
    manager.unload(.{ .scene = demo });
    try testing.expectError(error.FileNotFound, manager.status(.{ .scene = demo }));
    manager.unload(.{ .scene = demo });
    try testing.expectError(error.AssetNotLoaded, manager.status(.{ .scene = demo }));

    // With every owner gone, a load reads the file again.
    try manager.loadScene(demo);
    defer manager.unload(.{ .scene = demo });
    try manager.wait(.{ .scene = demo });
    try testing.expectEqualStrings(scene_bytes, manager.sceneBytes(demo).?);
}

test "out of memory, a load is refused at once or reports it, and leaves nothing behind" {
    // Each allocation of a load made to fail in turn: refused, it took no reference; started, its
    // failure is the load's, and the unload that balances it frees what it made — the testing
    // allocator reports a leak otherwise.
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);

    var fail_index: usize = 0;
    while (true) : (fail_index += 1) {
        var failing = testing.FailingAllocator.init(testing.allocator, .{});
        var manager = try Manager(.{}).init(failing.allocator(), single_threaded.io(), {}, null, root);
        defer manager.deinit();
        failing.fail_index = failing.alloc_index + fail_index;
        manager.loadTilemap(ground) catch |err| {
            try testing.expectEqual(error.OutOfMemory, err);
            try testing.expectError(error.AssetNotLoaded, manager.status(.{ .tilemap = ground }));
            continue;
        };
        defer manager.unload(.{ .tilemap = ground });
        if (manager.wait(.{ .tilemap = ground })) {
            try testing.expect(!failing.has_induced_failure);
            try testing.expectEqual(2, manager.tilemap(ground).?.width);
            break;
        } else |err| {
            try testing.expectEqual(error.OutOfMemory, err);
            try testing.expectEqual(null, manager.tilemap(ground));
        }
    }
}

test "a tilemap asset is parsed on load, resident until its last unload, and missing when unnamed" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();

    try testing.expectEqual(null, manager.tilemap(ground));
    try manager.loadTilemap(ground);
    try manager.wait(.{ .tilemap = ground });
    const map = manager.tilemap(ground).?;
    try testing.expectEqual(@as(u32, 2), map.width);
    try testing.expectEqualStrings("ground", map.tile(0, 0).?.sprite);
    try testing.expectEqual(null, map.tile(1, 0));

    // A second load is a second reference to the same parse, not a second one.
    try manager.loadTilemap(ground);
    try manager.wait(.{ .tilemap = ground });
    try testing.expectEqual(map, manager.tilemap(ground).?);

    manager.unload(.{ .tilemap = ground });
    try testing.expectEqual(map, manager.tilemap(ground).?);
    manager.unload(.{ .tilemap = ground });
    try testing.expectEqual(null, manager.tilemap(ground));

    const unknown: asset.TilemapHandle = .fromInt(0x00000000_0000_4000_8000_000000000099);
    try testing.expectError(error.AssetNotFound, manager.loadTilemap(unknown));
}

test "a rig and a rig clip are parsed on load without a GPU, resident until their last unload, and missing when unnamed" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();

    try testing.expectEqual(null, manager.rig(fixtures.knight));
    try manager.loadRig(fixtures.knight);
    try manager.wait(.{ .rig = fixtures.knight });
    const rig = manager.rig(fixtures.knight).?;
    try testing.expectEqual(@as(usize, 2), rig.bones.len);
    try testing.expectEqualStrings("sword", rig.attachments[0].name);
    // A second load is a second reference to the same parse.
    try manager.loadRig(fixtures.knight);
    try manager.wait(.{ .rig = fixtures.knight });
    try testing.expectEqual(rig, manager.rig(fixtures.knight).?);
    manager.unload(.{ .rig = fixtures.knight });
    try testing.expectEqual(rig, manager.rig(fixtures.knight).?);
    manager.unload(.{ .rig = fixtures.knight });
    try testing.expectEqual(null, manager.rig(fixtures.knight));

    try manager.loadRigClip(fixtures.knight_swing);
    try manager.wait(.{ .rig_clip = fixtures.knight_swing });
    const clip = manager.rigClip(fixtures.knight_swing).?;
    try testing.expectEqual(@as(f32, 0.5), clip.duration);
    try testing.expectEqualStrings("hit", clip.events[0].name);
    // Loaded alone: its rig is not loaded with it.
    try testing.expectEqual(null, manager.rig(fixtures.knight));
    manager.unload(.{ .rig_clip = fixtures.knight_swing });
    try testing.expectEqual(null, manager.rigClip(fixtures.knight_swing));

    try testing.expectError(error.AssetNotFound, manager.loadRig(.fromInt(0x00000000_0000_4000_8000_000000000099)));
    try testing.expectError(error.AssetNotFound, manager.loadRigClip(.fromInt(0x00000000_0000_4000_8000_000000000099)));
}

test "a malformed rig or rig clip is refused by name, and nothing is resident" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();
    // A rig of no bone, and a clip of no duration: each the format's refusal.
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "rigs/knight.json", .data = "{\"format\":\"egg9.rig\",\"version\":1,\"bones\":[]}" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "rig_clips/knight_swing.json", .data = "{\"format\":\"egg9.rig_clip\",\"version\":1,\"rig\":\"5c6d7e8f-9a0b-4c1d-8e2f-3a4b5c6d7e8f\",\"duration\":0}" });

    const level = testing.log_level;
    testing.log_level = .err;
    defer testing.log_level = level;
    try manager.loadRig(fixtures.knight);
    defer manager.unload(.{ .rig = fixtures.knight });
    try testing.expectError(error.RigInvalid, manager.wait(.{ .rig = fixtures.knight }));
    try testing.expectEqual(null, manager.rig(fixtures.knight));
    try manager.loadRigClip(fixtures.knight_swing);
    defer manager.unload(.{ .rig_clip = fixtures.knight_swing });
    try testing.expectError(error.RigClipInvalid, manager.wait(.{ .rig_clip = fixtures.knight_swing }));
    try testing.expectEqual(null, manager.rigClip(fixtures.knight_swing));
}

test "a reload reads a rig and a rig clip a build changed again, each where it was" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    const root = try makeArtifactRoot(arena, &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();
    try manager.loadRig(fixtures.knight);
    defer manager.unload(.{ .rig = fixtures.knight });
    try manager.wait(.{ .rig = fixtures.knight });
    try manager.loadRigClip(fixtures.knight_swing);
    defer manager.unload(.{ .rig_clip = fixtures.knight_swing });
    try manager.wait(.{ .rig_clip = fixtures.knight_swing });
    const rig = manager.rig(fixtures.knight).?;
    const clip = manager.rigClip(fixtures.knight_swing).?;

    // A build moved every artifact, and gave the rig a third bone and the clip a longer swing.
    try fixtures.rebuildArtifactRoot(arena, &tmp, "next", scene_bytes, fixtures.tilemap_bytes);
    try tmp.dir.createDirPath(testing.io, "next/rigs");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "next/rigs/knight.json", .data =
        \\{"format":"egg9.rig","version":1,"bones":[{"name":"root"},{"name":"arm","parent":"root"},{"name":"head","parent":"root"}]}
    });
    try tmp.dir.createDirPath(testing.io, "next/rig_clips");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "next/rig_clips/knight_swing.json", .data =
        \\{"format":"egg9.rig_clip","version":1,"rig":"5c6d7e8f-9a0b-4c1d-8e2f-3a4b5c6d7e8f","duration":0.75}
    });
    try testing.expectEqual(2, try manager.reloadChanged());
    // Each where it was, holding what the build made.
    try testing.expectEqual(rig, manager.rig(fixtures.knight).?);
    try testing.expectEqual(@as(usize, 3), rig.bones.len);
    try testing.expectEqual(clip, manager.rigClip(fixtures.knight_swing).?);
    try testing.expectEqual(@as(f32, 0.75), clip.duration);
}

test "two owners of one asset: it outlives the first to unload and goes with the last" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();

    // An editor holds the tilemap; a game it hosts loads it too, and stops first.
    try manager.loadTilemap(ground);
    try manager.wait(.{ .tilemap = ground });
    const editors = manager.tilemap(ground).?;
    try manager.loadTilemap(ground);
    try manager.wait(.{ .tilemap = ground });
    manager.unload(.{ .tilemap = ground });
    try testing.expectEqual(editors, manager.tilemap(ground).?);

    // The editor's own unload is the last, and frees it.
    manager.unload(.{ .tilemap = ground });
    try testing.expectEqual(null, manager.tilemap(ground));

    // Past the last reference an unload is a no-op, not an underflow that would swallow a later load.
    manager.unload(.{ .tilemap = ground });
    try manager.loadTilemap(ground);
    try manager.wait(.{ .tilemap = ground });
    try testing.expect(manager.tilemap(ground) != null);
    manager.unload(.{ .tilemap = ground });
    try testing.expectEqual(null, manager.tilemap(ground));
}

test "a reload reads again what a build changed, in place and its count kept, and leaves the rest" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    const root = try makeArtifactRoot(arena, &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();
    try manager.loadScene(demo);
    try manager.wait(.{ .scene = demo });
    try manager.loadScene(demo);
    try manager.wait(.{ .scene = demo });
    try manager.loadTilemap(ground);
    try manager.wait(.{ .tilemap = ground });
    try manager.loadPrefab(coin);
    try manager.wait(.{ .prefab = coin });
    const map = manager.tilemap(ground).?;
    const prefab = manager.prefabBytes(coin).?.ptr;

    // The same manifest: nothing to read again, and the revision stays.
    try testing.expectEqual(0, try manager.reloadChanged());
    try testing.expectEqual(0, manager.revision);

    // A build moved every artifact, and changed two of them.
    const scene =
        \\{"format":"egg9.scene2d","version":2,"entities":[]}
    ;
    const tilemap =
        \\{"format":"egg9.tilemap","version":1,"atlas":"00000000-0000-4000-8000-0000000000a1","width":3,"height":1,
        \\ "palette":[{"sprite":"ground","solid":true}],"cells":[1,0,1]}
    ;
    try fixtures.rebuildArtifactRoot(arena, &tmp, "next", scene, tilemap);
    try testing.expectEqual(2, try manager.reloadChanged());
    try testing.expectEqual(1, manager.revision);
    try testing.expectEqualStrings(scene, manager.sceneBytes(demo).?);
    // The map where it was, holding the new cells.
    try testing.expectEqual(map, manager.tilemap(ground).?);
    try testing.expectEqual(3, map.width);
    // Moved but the same bytes: not read again.
    try testing.expectEqual(prefab, manager.prefabBytes(coin).?.ptr);

    // Both of the scene's references survived the reload.
    manager.unload(.{ .scene = demo });
    try testing.expect(manager.sceneBytes(demo) != null);
    manager.unload(.{ .scene = demo });
    try testing.expectEqual(null, manager.sceneBytes(demo));
    manager.unload(.{ .tilemap = ground });
    manager.unload(.{ .prefab = coin });
}

test "out of memory, a reload changes nothing, and the next one finds every change" {
    // Each allocation of the reload made to fail in turn. One that fails must leave the manifest and
    // each asset as they were: an asset left unread under the new manifest would never be compared
    // again, and the old resource kept by swallowing the failure would hide exactly that.
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const rebuilt_scene =
        \\{"format":"egg9.scene2d","version":2,"entities":[]}
    ;
    const rebuilt_tilemap =
        \\{"format":"egg9.tilemap","version":1,"atlas":"00000000-0000-4000-8000-0000000000a1","width":3,"height":1,
        \\ "palette":[{"sprite":"ground","solid":true}],"cells":[1,0,1]}
    ;

    var fail_index: usize = 0;
    while (true) : (fail_index += 1) {
        const root = try makeArtifactRoot(arena, &tmp);
        var failing = testing.FailingAllocator.init(testing.allocator, .{});
        var manager = try Manager(.{}).init(failing.allocator(), single_threaded.io(), {}, null, root);
        defer manager.deinit();
        try manager.loadScene(demo);
        try manager.wait(.{ .scene = demo });
        try manager.loadTilemap(ground);
        try manager.wait(.{ .tilemap = ground });
        try fixtures.rebuildArtifactRoot(arena, &tmp, "next", rebuilt_scene, rebuilt_tilemap);

        failing.fail_index = failing.alloc_index + fail_index;
        if (manager.reloadChanged()) |reloaded| {
            try testing.expect(!failing.has_induced_failure);
            try testing.expectEqual(2, reloaded);
            break;
        } else |err| {
            try testing.expectEqual(error.OutOfMemory, err);
            try testing.expectEqualStrings(scene_bytes, manager.sceneBytes(demo).?);
            try testing.expectEqual(2, manager.tilemap(ground).?.width);
            try testing.expectEqual(0, manager.revision);
        }
        // With memory again, the next reload finds both changes: the old manifest was put back.
        failing.fail_index = std.math.maxInt(usize);
        try testing.expectEqual(2, try manager.reloadChanged());
        try testing.expectEqualStrings(rebuilt_scene, manager.sceneBytes(demo).?);
    }
}

test "a shader is its SPIR-V and the MSL beside it, and refused without its MSL" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();
    try tmp.dir.createDirPath(testing.io, "shaders");
    const words = [_]u32{ 0x07230203, 0x00010600 };
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "shaders/tint.spv", .data = std.mem.sliceAsBytes(&words) });

    const level = testing.log_level;
    testing.log_level = .err;
    try manager.loadShader(fixtures.tint);
    try testing.expectError(error.FileNotFound, manager.wait(.{ .shader = fixtures.tint }));
    manager.unload(.{ .shader = fixtures.tint });
    testing.log_level = level;

    const msl = "fragment float4 main0() { return 1; }\n";
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "shaders/tint.metal", .data = msl });
    try manager.loadShader(fixtures.tint);
    defer manager.unload(.{ .shader = fixtures.tint });
    try manager.wait(.{ .shader = fixtures.tint });
    const code = manager.shaderCode(fixtures.tint).?;
    try testing.expectEqualSlices(u32, &words, code.spirv);
    try testing.expectEqualStrings(msl, code.msl);
    try testing.expectEqual(0, code.msl.ptr[code.msl.len]);
    try testing.expectEqualStrings("main", code.entry_point);
}

test "an artifact that is not what its kind needs is refused by name: a shader not whole words, a malformed tilemap" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();
    try tmp.dir.createDirPath(testing.io, "shaders");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "shaders/tint.spv", .data = "abc" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "tilemaps/ground.json", .data = "{\"format\":\"egg9.tilemap\",\"version\":1}" });

    const level = testing.log_level;
    testing.log_level = .err;
    defer testing.log_level = level;
    try manager.loadShader(fixtures.tint);
    defer manager.unload(.{ .shader = fixtures.tint });
    try testing.expectError(error.ShaderArtifactInvalid, manager.wait(.{ .shader = fixtures.tint }));
    try manager.loadTilemap(ground);
    defer manager.unload(.{ .tilemap = ground });
    try testing.expectError(error.TilemapInvalid, manager.wait(.{ .tilemap = ground }));
    try testing.expectEqual(null, manager.tilemap(ground));
}

test "a manifest that cannot be read leaves everything loaded as it was" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();
    try manager.loadScene(demo);
    defer manager.unload(.{ .scene = demo });
    try manager.wait(.{ .scene = demo });

    try tmp.dir.writeFile(testing.io, .{ .sub_path = asset.manifest_file_name, .data = "{ half written" });
    {
        // Not read is a warning.
        const level = testing.log_level;
        testing.log_level = .err;
        defer testing.log_level = level;
        try testing.expectError(error.AssetManifestInvalid, manager.reloadChanged());
    }
    try testing.expectEqualStrings(scene_bytes, manager.sceneBytes(demo).?);
    try testing.expectEqual(0, manager.revision);
}

test "another root is served once nothing is loaded, and one that cannot be read leaves the old" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var first_tmp = testing.tmpDir(.{});
    defer first_tmp.cleanup();
    var second_tmp = testing.tmpDir(.{});
    defer second_tmp.cleanup();
    const first = try makeArtifactRoot(arena, &first_tmp);
    const second = try makeArtifactRoot(arena, &second_tmp);
    // The same scene, another project's bytes for it.
    const other_scene = "{\"format\":\"egg9.scene2d\",\"version\":2,\"entities\":[]}";
    try second_tmp.dir.writeFile(testing.io, .{ .sub_path = "scenes/demo.json", .data = other_scene });

    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, first);
    defer manager.deinit();
    try manager.loadScene(demo);
    // Loaded, though perhaps still loading: refused either way.
    try testing.expectError(error.AssetsStillLoaded, manager.openRoot(second));
    try manager.wait(.{ .scene = demo });
    try testing.expectEqualStrings(scene_bytes, manager.sceneBytes(demo).?);
    manager.unload(.{ .scene = demo });

    const before = manager.revision;
    try manager.openRoot(second);
    try testing.expect(manager.revision != before);
    try manager.loadScene(demo);
    try manager.wait(.{ .scene = demo });
    try testing.expectEqualStrings(other_scene, manager.sceneBytes(demo).?);
    manager.unload(.{ .scene = demo });

    // No manifest there: refused, with a warning, and the second root is still what is served.
    {
        const level = testing.log_level;
        testing.log_level = .err;
        defer testing.log_level = level;
        try testing.expectError(error.AssetManifestUnreadable, manager.openRoot(try std.fs.path.join(arena, &.{ second, "scenes" })));
    }
    try manager.loadScene(demo);
    defer manager.unload(.{ .scene = demo });
    try manager.wait(.{ .scene = demo });
    try testing.expectEqualStrings(other_scene, manager.sceneBytes(demo).?);
}

test "a load's work runs within its call on a single-threaded Io, and finishes at the next finishLoads" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, single_threaded.io(), {}, null, root);
    defer manager.deinit();

    try manager.loadScene(demo);
    defer manager.unload(.{ .scene = demo });
    // Read already, but not yet the manager's: finished on its own thread, at the next collection.
    try testing.expectEqual(null, manager.sceneBytes(demo));
    try testing.expectEqual(1, manager.finishLoads());
    try testing.expectEqualStrings(scene_bytes, manager.sceneBytes(demo).?);
    try testing.expectEqual(0, manager.finishLoads());
}

test "on a threaded Io a load finishes once its work is done, by finishLoads or by status" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();

    try manager.loadScene(demo);
    defer manager.unload(.{ .scene = demo });
    while (manager.sceneBytes(demo) == null) _ = manager.finishLoads();
    try testing.expectEqualStrings(scene_bytes, manager.sceneBytes(demo).?);

    try manager.loadTilemap(ground);
    defer manager.unload(.{ .tilemap = ground });
    while (try manager.status(.{ .tilemap = ground }) == .loading) {}
    try testing.expectEqual(2, manager.tilemap(ground).?.width);
}

test "the last unload of a load still working abandons it, whatever its work has done" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    // On a pool, the work is anywhere from not started to done when the unload comes; inline, it is
    // done. The testing allocator reports anything either leaves behind.
    for ([_]std.Io{ testing.io, single_threaded.io() }) |io| {
        var manager = try Manager(.{}).init(testing.allocator, io, {}, null, root);
        defer manager.deinit();
        try manager.loadTilemap(ground);
        try manager.loadScene(demo);
        manager.unload(.{ .tilemap = ground });
        manager.unload(.{ .scene = demo });
        try testing.expectError(error.AssetNotLoaded, manager.status(.{ .tilemap = ground }));
        try testing.expectEqual(0, manager.finishLoads());
        // And a manager going away with a load still working abandons it alike.
        try manager.loadPrefab(coin);
    }
}

test "a reload finishes the loads still working before it compares, so a build during one is seen" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try makeArtifactRoot(arena, &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, root);
    defer manager.deinit();

    // Started under the first manifest, perhaps read before the build, perhaps after.
    try manager.loadScene(demo);
    defer manager.unload(.{ .scene = demo });
    const rebuilt =
        \\{"format":"egg9.scene2d","version":2,"entities":[]}
    ;
    try fixtures.rebuildArtifactRoot(arena, &tmp, "next", rebuilt, fixtures.tilemap_bytes);
    _ = try manager.reloadChanged();
    try testing.expectEqualStrings(rebuilt, manager.sceneBytes(demo).?);
}

/// `mixer`'s next 512 frames, the last frame's left sample: past the gain ramp of a voice just played.
fn renderLastLeft(mixer: *Mixer) f32 {
    var out: [512 * Mixer.channels]f32 = undefined;
    mixer.render(&out);
    return out[out.len - Mixer.channels];
}

test "a sound is made in the mixer on load, counted, and destroyed with its last unload, its voices stopped" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var mixer: Mixer = try .init(testing.allocator, .{});
    defer mixer.deinit();
    const audio = mixer.audio();
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, audio, try makeArtifactRoot(arena_state.allocator(), &tmp));
    defer manager.deinit();
    const assets = manager.assets();

    try testing.expectEqual(null, assets.sound(chirp));
    try assets.loadSound(chirp);
    try assets.wait(.{ .sound = chirp });
    const made = assets.sound(chirp).?;
    // 800 mono frames at 8 kHz.
    try testing.expectEqual(1, made.channels);
    try testing.expectEqual(std.Io.Duration.fromMilliseconds(100), made.duration);

    // The mixer plays the file's frames: every sample half of full scale, an unplaced mono voice at its
    // center by the equal-power law, √½ to each side.
    const voice = try audio.play(.{ .sound = made.handle, .looping = true });
    try testing.expectApproxEqAbs(0.5 * @sqrt(0.5), renderLastLeft(&mixer), 1e-4);

    // A second load is a second reference to the same sound.
    try assets.loadSound(chirp);
    try assets.wait(.{ .sound = chirp });
    try testing.expectEqual(made.handle, assets.sound(chirp).?.handle);
    assets.unload(.{ .sound = chirp });
    try testing.expectEqual(made.handle, assets.sound(chirp).?.handle);
    try testing.expect(audio.isPlaying(voice));

    // The last unload destroys it: its voice stopped, its handle naming nothing.
    assets.unload(.{ .sound = chirp });
    try testing.expectEqual(null, assets.sound(chirp));
    try testing.expect(!audio.isPlaying(voice));
    try testing.expectError(error.SoundNotFound, audio.play(.{ .sound = made.handle }));
    try testing.expectEqual(0, renderLastLeft(&mixer));
}

test "without audio, a sound's load is refused at once by name and nothing is held" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, null, try makeArtifactRoot(arena_state.allocator(), &tmp));
    defer manager.deinit();
    const assets = manager.assets();

    try testing.expectError(error.AssetNeedsAudio, assets.loadSound(chirp));
    try testing.expectError(error.AssetNotLoaded, assets.status(.{ .sound = chirp }));
    try testing.expectEqual(null, assets.sound(chirp));
}

test "a sound whose file is not one is refused by the format's name, and its failure held until the last unload" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var mixer: Mixer = try .init(testing.allocator, .{});
    defer mixer.deinit();
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, mixer.audio(), try makeArtifactRoot(arena_state.allocator(), &tmp));
    defer manager.deinit();

    {
        // A broken artifact is a warning.
        const level = testing.log_level;
        testing.log_level = .err;
        defer testing.log_level = level;
        try manager.loadSound(fixtures.cracked);
        try testing.expectError(error.SoundClipLengthMismatch, manager.wait(.{ .sound = fixtures.cracked }));
    }
    try testing.expectError(error.SoundClipLengthMismatch, manager.status(.{ .sound = fixtures.cracked }));
    try testing.expectEqual(null, manager.sound(fixtures.cracked));
    manager.unload(.{ .sound = fixtures.cracked });
    try testing.expectError(error.AssetNotLoaded, manager.status(.{ .sound = fixtures.cracked }));
}

test "a reload replaces a sound a build changed, stopping the old one's voices, and keeps one moved unchanged" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var mixer: Mixer = try .init(testing.allocator, .{});
    defer mixer.deinit();
    const audio = mixer.audio();
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, audio, try makeArtifactRoot(arena, &tmp));
    defer manager.deinit();
    try manager.loadSound(chirp);
    defer manager.unload(.{ .sound = chirp });
    try manager.wait(.{ .sound = chirp });
    const first = manager.sound(chirp).?.handle;
    const voice = try audio.play(.{ .sound = first, .looping = true });

    // Moved, the same bytes: kept, its voice playing on.
    try fixtures.rebuildArtifactRoot(arena, &tmp, "next", scene_bytes, fixtures.tilemap_bytes);
    try fixtures.writeSound(arena, &tmp, "next/sounds", "chirp", 1, 8000, &fixtures.chirp_samples);
    try testing.expectEqual(0, try manager.reloadChanged());
    try testing.expectEqual(first, manager.sound(chirp).?.handle);
    try testing.expect(audio.isPlaying(voice));

    // Made stereo by the next build: a new sound, the old one destroyed with its voice, the revision moving.
    try fixtures.rebuildArtifactRoot(arena, &tmp, "again", scene_bytes, fixtures.tilemap_bytes);
    try fixtures.writeSound(arena, &tmp, "again/sounds", "chirp", 2, 8000, &fixtures.chirp_stereo_samples);
    try testing.expectEqual(1, try manager.reloadChanged());
    try testing.expectEqual(1, manager.revision);
    const replaced = manager.sound(chirp).?;
    try testing.expectEqual(2, replaced.channels);
    try testing.expect(!replaced.handle.eql(first));
    try testing.expect(!audio.isPlaying(voice));
    try testing.expectError(error.SoundNotFound, audio.play(.{ .sound = first }));
    _ = try audio.play(.{ .sound = replaced.handle });
}

test "out of memory, a sound's load is refused at once or reports it, and leaves nothing in the manager or the mixer" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);

    var fail_index: usize = 0;
    while (true) : (fail_index += 1) {
        // The mixer on the same allocator, so making the sound in it fails in turn too.
        var failing = testing.FailingAllocator.init(testing.allocator, .{});
        var mixer: Mixer = try .init(failing.allocator(), .{});
        defer mixer.deinit();
        var manager = try Manager(.{}).init(failing.allocator(), single_threaded.io(), {}, mixer.audio(), root);
        defer manager.deinit();
        failing.fail_index = failing.alloc_index + fail_index;
        manager.loadSound(chirp) catch |err| {
            try testing.expectEqual(error.OutOfMemory, err);
            try testing.expectError(error.AssetNotLoaded, manager.status(.{ .sound = chirp }));
            continue;
        };
        defer manager.unload(.{ .sound = chirp });
        if (manager.wait(.{ .sound = chirp })) {
            try testing.expect(!failing.has_induced_failure);
            try testing.expectEqual(1, manager.sound(chirp).?.channels);
            break;
        } else |err| {
            try testing.expectEqual(error.OutOfMemory, err);
            try testing.expectEqual(null, manager.sound(chirp));
            try testing.expectEqual(0, mixer.sounds.count());
        }
    }
}

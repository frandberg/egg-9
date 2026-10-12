//! The asset manager against a real artifact root on disk, headless.
//!
//! `Manager(.{})` has no GPU, which is what makes it testable at all: every operation that does not
//! upload — shaders, scenes, `unload`, the manifest itself — works without one, and those are the
//! paths here. The manifest is written with `asset.Manifest`'s own `write`, from a parsed registry,
//! so this test cannot drift from either format.

const std = @import("std");
const asset = @import("asset");
const engine = @import("egg-9");
const Manager = @import("Manager.zig").Manager;

const testing = std.testing;

const scene_bytes =
    \\{"format":"egg9.scene","version":2,"entities":[
    \\  {"uuid":"00000000-0000-4000-8000-000000000001","components":{"health":{"hp":7}}}
    \\]}
;

const tilemap_bytes =
    \\{"format":"egg9.tilemap","version":1,"atlas":"23d87d0e-cb5a-4e3e-b8c0-63e03bee5ff8","width":2,"height":1,
    \\ "palette":[{"sprite":"ground_top","solid":true}],"cells":[1,0]}
;

const registry_json =
    \\[{"name":"demo","uuid":"8a6f2c1e-3b4d-4e5f-9a0b-1c2d3e4f5a6b","source_path":"scenes/demo.json","metadata":{"scene":{}}},
    \\ {"name":"ground","uuid":"5b1e0c3a-7d2f-4a6b-8c9d-0e1f2a3b4c5d","source_path":"tilemaps/ground.json","metadata":{"tilemap":{}}}]
;

/// An artifact root holding `manifest.json` (relative paths, as a packaged install has them) and the
/// scene and tilemap it names. Returns the root's path relative to the working directory, which is where
/// `std.testing.tmpDir` puts it.
fn makeArtifactRoot(arena: std.mem.Allocator, tmp: *std.testing.TmpDir) ![]const u8 {
    const registry = try asset.Registry.parse(arena, registry_json);
    const manifest = try asset.Manifest.fromRegistry(arena, registry, null);

    var manifest_out: std.Io.Writer.Allocating = .init(arena);
    try manifest.write(&manifest_out.writer);

    try tmp.dir.writeFile(testing.io, .{ .sub_path = asset.manifest_file_name, .data = manifest_out.written() });
    try tmp.dir.createDirPath(testing.io, "scenes");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "scenes/demo.json", .data = scene_bytes });
    try tmp.dir.createDirPath(testing.io, "tilemaps");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "tilemaps/ground.json", .data = tilemap_bytes });

    return std.fs.path.join(arena, &.{ ".zig-cache", "tmp", &tmp.sub_path });
}

const demo: asset.SceneHandle = .fromInt(0x8a6f2c1e_3b4d_4e5f_9a0b_1c2d3e4f5a6b);

test "a scene asset is read on load, resident until its last unload, and parses into authored entities" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, root);
    defer manager.deinit();

    // Access never loads.
    try testing.expectEqual(null, manager.sceneBytes(demo));

    try manager.loadScene(demo);
    try testing.expectEqualStrings(scene_bytes, manager.sceneBytes(demo).?);

    // A second load is a second reference to the same bytes, not a second read into a second buffer.
    const first = manager.sceneBytes(demo).?.ptr;
    try manager.loadScene(demo);
    try testing.expectEqual(first, manager.sceneBytes(demo).?.ptr);

    // One unload gives back one reference; the other load still holds the bytes.
    manager.unload(.{ .scene = demo });
    try testing.expectEqual(first, manager.sceneBytes(demo).?.ptr);

    // The whole chain: what the loader hands back is what `Scene.parse` reads.
    const Authored = struct { health: struct { hp: u8 } };
    var level = try engine.scene.Scene(Authored).parse(testing.allocator, manager.sceneBytes(demo).?, null);
    defer level.deinit();
    manager.unload(.{ .scene = demo });

    // `parse` copied what it needed, so the scene outlives the bytes.
    try testing.expectEqual(null, manager.sceneBytes(demo));
    try testing.expectEqual(@as(usize, 1), level.count());
    try testing.expectEqual(@as(u8, 7), level.all(.health).values[0].hp);
}

test "a scene the manifest does not name is not found" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, root);
    defer manager.deinit();

    const unknown: asset.SceneHandle = .fromInt(0x00000000_0000_4000_8000_000000000099);
    try testing.expectError(error.AssetNotFound, manager.loadScene(unknown));
    try testing.expectEqual(null, manager.sceneBytes(unknown));
}

const ground: asset.TilemapHandle = .fromInt(0x5b1e0c3a_7d2f_4a6b_8c9d_0e1f2a3b4c5d);

test "without a GPU, texture and atlas loads fail by name and nothing is resident" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, root);
    defer manager.deinit();
    const assets = manager.assets();

    // Through the one `Assets` type every config shares: an error at the load, not a compile error.
    const texture: asset.TextureHandle = .fromInt(0x00000000_0000_4000_8000_000000000011);
    const atlas: asset.AtlasHandle = .fromInt(0x00000000_0000_4000_8000_000000000012);
    try testing.expectError(error.NeedsGpu, assets.loadTexture(texture));
    try testing.expectError(error.NeedsGpu, assets.loadAtlas(atlas));
    try testing.expectError(error.NeedsGpu, assets.waitUntilResident(.{ .atlas = atlas }));
    try testing.expectEqual(null, assets.texture(texture));
    try testing.expect(assets.atlas(atlas) == null);
    // A kind with no upload has nothing to wait for, with a GPU or without.
    try assets.loadTilemap(ground);
    defer assets.unload(.{ .tilemap = ground });
    try assets.waitUntilResident(.{ .tilemap = ground });
}

test "a tilemap asset is parsed on load, resident until its last unload, and missing when unnamed" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, root);
    defer manager.deinit();

    try testing.expectEqual(null, manager.tilemap(ground));
    try manager.loadTilemap(ground);
    const map = manager.tilemap(ground).?;
    try testing.expectEqual(@as(u32, 2), map.width);
    try testing.expectEqualStrings("ground_top", map.tile(0, 0).?.sprite);
    try testing.expectEqual(null, map.tile(1, 0));

    // A second load is a second reference to the same parse, not a second one.
    try manager.loadTilemap(ground);
    try testing.expectEqual(map, manager.tilemap(ground).?);

    manager.unload(.{ .tilemap = ground });
    try testing.expectEqual(map, manager.tilemap(ground).?);
    manager.unload(.{ .tilemap = ground });
    try testing.expectEqual(null, manager.tilemap(ground));

    const unknown: asset.TilemapHandle = .fromInt(0x00000000_0000_4000_8000_000000000099);
    try testing.expectError(error.AssetNotFound, manager.loadTilemap(unknown));
}

test "a replaced tilemap shows its new cells through the same pointer, and keeps its count" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, root);
    defer manager.deinit();

    try manager.loadTilemap(ground);
    const map = manager.tilemap(ground).?;
    // Painted: the empty cell filled, through an edited copy the caller owns and then frees.
    var edited = try map.clone(arena_state.allocator());
    const cells = try arena_state.allocator().dupe(u16, edited.cells);
    cells[1] = 1;
    edited.cells = cells;
    try manager.assetEdits().replaceTilemap(ground, &edited);
    @memset(cells, 0);

    try testing.expectEqual(map, manager.tilemap(ground).?);
    const painted = map.tile(1, 0) orelse return error.CellNotPainted;
    try testing.expectEqualStrings("ground_top", painted.sprite);
    // Still one reference: the one unload frees it.
    manager.unload(.{ .tilemap = ground });
    try testing.expectEqual(null, manager.tilemap(ground));
}

test "an invalid replacement is refused and the loaded map kept; an unloaded one is an error" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, root);
    defer manager.deinit();

    try testing.expectError(error.AssetNotLoaded, manager.replaceTilemap(ground, &.{ .atlas = "", .width = 0, .height = 0, .palette = &.{}, .cells = &.{} }));
    try manager.loadTilemap(ground);
    var edited = manager.tilemap(ground).?.*;
    // A cell naming the palette's second entry, which it does not have.
    edited.cells = &.{ 1, 2 };
    try testing.expectError(error.TilemapPaletteIndex, manager.replaceTilemap(ground, &edited));
    try testing.expectEqual(null, manager.tilemap(ground).?.tile(1, 0));
}

test "two owners of one asset: it outlives the first to unload and goes with the last" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, root);
    defer manager.deinit();

    // An editor holds the tilemap; a game it hosts loads it too, and stops first.
    try manager.loadTilemap(ground);
    const editors = manager.tilemap(ground).?;
    try manager.loadTilemap(ground);
    manager.unload(.{ .tilemap = ground });
    try testing.expectEqual(editors, manager.tilemap(ground).?);

    // The editor's own unload is the last, and frees it.
    manager.unload(.{ .tilemap = ground });
    try testing.expectEqual(null, manager.tilemap(ground));

    // Past the last reference an unload is a no-op, not an underflow that would swallow a later load.
    manager.unload(.{ .tilemap = ground });
    try manager.loadTilemap(ground);
    try testing.expect(manager.tilemap(ground) != null);
    manager.unload(.{ .tilemap = ground });
    try testing.expectEqual(null, manager.tilemap(ground));
}

test "two sets share a map: it outlives the set that goes first, and goes with the other" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, root);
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
    // with the map resident all along — which is what the editor's "already loaded?" check got wrong.
    var bystander: engine.AssetSet = .init(testing.allocator, manager.assets());
    defer bystander.deinit();
    try testing.expect(!bystander.holds(.{ .tilemap = ground }));
}

test "a set's getters answer for what it holds, not for what is loaded" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try makeArtifactRoot(arena_state.allocator(), &tmp);
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, root);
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
    var manager = try Manager(.{}).init(testing.allocator, testing.io, {}, root);
    defer manager.deinit();

    // Another owner's reference, which this set's failed loads must never give back.
    try manager.loadTilemap(ground);
    defer manager.unload(.{ .tilemap = ground });
    var set: engine.AssetSet = .init(testing.allocator, manager.assets());
    const unknown: asset.TilemapHandle = .fromInt(0x00000000_0000_4000_8000_000000000099);
    try testing.expectError(error.AssetNotFound, set.loadTilemap(unknown));
    try testing.expectError(error.NeedsGpu, set.loadTexture(.fromInt(0x00000000_0000_4000_8000_000000000011)));
    try testing.expect(!set.holds(.{ .tilemap = unknown }));
    set.deinit();
    try testing.expect(manager.tilemap(ground) != null);
}

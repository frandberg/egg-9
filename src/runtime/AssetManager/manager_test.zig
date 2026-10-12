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

const registry_json =
    \\[{"name":"demo","uuid":"8a6f2c1e-3b4d-4e5f-9a0b-1c2d3e4f5a6b","source_path":"scenes/demo.json","metadata":{"scene":{}}}]
;

/// An artifact root holding `manifest.json` (relative paths, as a packaged install has them) and the
/// scene it names. Returns the root's path relative to the working directory, which is where
/// `std.testing.tmpDir` puts it.
fn makeArtifactRoot(arena: std.mem.Allocator, tmp: *std.testing.TmpDir) ![]const u8 {
    const registry = try asset.Registry.parse(arena, registry_json);
    const manifest = try asset.Manifest.fromRegistry(arena, registry, null);

    var manifest_out: std.Io.Writer.Allocating = .init(arena);
    try manifest.write(&manifest_out.writer);

    try tmp.dir.writeFile(testing.io, .{ .sub_path = asset.manifest_file_name, .data = manifest_out.written() });
    try tmp.dir.createDirPath(testing.io, "scenes");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "scenes/demo.json", .data = scene_bytes });

    return std.fs.path.join(arena, &.{ ".zig-cache", "tmp", &tmp.sub_path });
}

const demo: asset.SceneHandle = .fromInt(0x8a6f2c1e_3b4d_4e5f_9a0b_1c2d3e4f5a6b);

test "a scene asset is read on load, resident until unload, and parses into authored entities" {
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

    // Idempotent: the same bytes, not a second read into a second buffer.
    const first = manager.sceneBytes(demo).?.ptr;
    try manager.loadScene(demo);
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

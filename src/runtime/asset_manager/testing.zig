//! What the asset manager's tests share: an artifact root on disk — a scene, a tilemap and a prefab, and the
//! manifest naming them, written with `asset.Manifest`'s own `write` so no test drifts from the format.
//!
//! **Test builds only**, reached as `Manager.testing` — by the manager's own tests and by
//! `tests/assets/asset_set.zig`, which drives the engine's `AssetSet` against a real manager — as
//! `vulkan.testing` is the device harness. The identities are made up: nothing here is any app's.

const std = @import("std");
const asset = @import("asset");

pub const scene_bytes =
    \\{"format":"egg9.scene","version":2,"entities":[
    \\  {"uuid":"00000000-0000-4000-8000-000000000001","components":{"health":{"hp":7}}}
    \\]}
;

/// A scene file of one entity, as a prefab is: a map drawn and collided, in the engine's components.
pub const prefab_bytes =
    \\{"format":"egg9.scene","version":2,"entities":[
    \\  {"uuid":"00000000-0000-4000-8000-000000000002","components":{
    \\    "tilemap":{"map":"5b1e0c3a-7d2f-4a6b-8c9d-0e1f2a3b4c5d"},
    \\    "tilemap_collider":{"map":"5b1e0c3a-7d2f-4a6b-8c9d-0e1f2a3b4c5d"}}}
    \\]}
;

/// A scene of two instances of that prefab: one taking everything from it, one overriding its map.
pub const placed_bytes =
    \\{"format":"egg9.scene","version":2,"entities":[
    \\  {"uuid":"00000000-0000-4000-8000-000000000011","components":{"tag":"first",
    \\    "prefab":"3c4d5e6f-7a8b-4c9d-8e0f-1a2b3c4d5e6f","transform":{"position":{"x":1,"y":0,"z":0}}}},
    \\  {"uuid":"00000000-0000-4000-8000-000000000012","components":{"tag":"second",
    \\    "prefab":"3c4d5e6f-7a8b-4c9d-8e0f-1a2b3c4d5e6f","transform":{"position":{"x":2,"y":0,"z":0}},
    \\    "tilemap":{"map":"00000000-0000-4000-8000-0000000000b2"}}}
    \\]}
;

pub const tilemap_bytes =
    \\{"format":"egg9.tilemap","version":1,"atlas":"00000000-0000-4000-8000-0000000000a1","width":2,"height":1,
    \\ "palette":[{"sprite":"ground","solid":true}],"cells":[1,0]}
;

const registry_json =
    \\[{"name":"demo","uuid":"8a6f2c1e-3b4d-4e5f-9a0b-1c2d3e4f5a6b","source_path":"scenes/demo.json","metadata":{"scene":{}}},
    \\ {"name":"ground","uuid":"5b1e0c3a-7d2f-4a6b-8c9d-0e1f2a3b4c5d","source_path":"tilemaps/ground.json","metadata":{"tilemap":{}}},
    \\ {"name":"coin","uuid":"3c4d5e6f-7a8b-4c9d-8e0f-1a2b3c4d5e6f","source_path":"prefabs/coin.json","metadata":{"prefab":{}}},
    \\ {"name":"placed","uuid":"6d7e8f90-1a2b-4c3d-8e4f-5a6b7c8d9e0f","source_path":"scenes/placed.json","metadata":{"scene":{}}}]
;

/// An artifact root holding `manifest.json` (relative paths, as a packaged install has them) and the
/// two scenes, the tilemap and the prefab it names. Returns the root's path relative to the working directory, which is where
/// `std.testing.tmpDir` puts it.
pub fn makeArtifactRoot(arena: std.mem.Allocator, tmp: *std.testing.TmpDir) ![]const u8 {
    const registry = try asset.Registry.parse(arena, registry_json);
    const manifest = try asset.Manifest.fromRegistry(arena, registry, null);

    var manifest_out: std.Io.Writer.Allocating = .init(arena);
    try manifest.write(&manifest_out.writer);

    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = asset.manifest_file_name, .data = manifest_out.written() });
    try tmp.dir.createDirPath(std.testing.io, "scenes");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "scenes/demo.json", .data = scene_bytes });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "scenes/placed.json", .data = placed_bytes });
    try tmp.dir.createDirPath(std.testing.io, "tilemaps");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "tilemaps/ground.json", .data = tilemap_bytes });
    try tmp.dir.createDirPath(std.testing.io, "prefabs");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "prefabs/coin.json", .data = prefab_bytes });

    return std.fs.path.join(arena, &.{ ".zig-cache", "tmp", &tmp.sub_path });
}

/// A build after the first: every artifact written again into `next/`, as a default build's land in a
/// new directory whenever one changes, the demo scene's and the tilemap's as given and the rest as they
/// were, and the manifest rewritten to name them there.
pub fn rebuildArtifactRoot(arena: std.mem.Allocator, tmp: *std.testing.TmpDir, scene: []const u8, tilemap: []const u8) !void {
    const registry = try asset.Registry.parse(arena, registry_json);
    const manifest = try asset.Manifest.fromRegistry(arena, registry, "next");
    var manifest_out: std.Io.Writer.Allocating = .init(arena);
    try manifest.write(&manifest_out.writer);

    try tmp.dir.createDirPath(std.testing.io, "next/scenes");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "next/scenes/demo.json", .data = scene });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "next/scenes/placed.json", .data = placed_bytes });
    try tmp.dir.createDirPath(std.testing.io, "next/tilemaps");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "next/tilemaps/ground.json", .data = tilemap });
    try tmp.dir.createDirPath(std.testing.io, "next/prefabs");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "next/prefabs/coin.json", .data = prefab_bytes });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = asset.manifest_file_name, .data = manifest_out.written() });
}

pub const demo: asset.SceneHandle = .fromInt(0x8a6f2c1e_3b4d_4e5f_9a0b_1c2d3e4f5a6b);

pub const ground: asset.TilemapHandle = .fromInt(0x5b1e0c3a_7d2f_4a6b_8c9d_0e1f2a3b4c5d);

pub const coin: asset.PrefabHandle = .fromInt(0x3c4d5e6f_7a8b_4c9d_8e0f_1a2b3c4d5e6f);

pub const placed: asset.SceneHandle = .fromInt(0x6d7e8f90_1a2b_4c3d_8e4f_5a6b7c8d9e0f);

//! What the asset manager's tests share: an artifact root on disk — scenes, a tilemap, a rig and its clip,
//! prefabs, meshes and sounds, and the manifest naming them, written with `asset.Manifest`'s own `write` so no test drifts from the format.
//!
//! **Test builds only**, reached as `Manager.testing` — by the manager's own tests and by
//! `tests/assets/asset_set.zig`, which drives the engine's `AssetSet` against a real manager — as
//! `metal.testing` is the device harness. The identities are made up: nothing here is any app's.

const std = @import("std");
const asset = @import("asset");

pub const scene_bytes =
    \\{"format":"egg9.scene2d","version":2,"entities":[
    \\  {"uuid":"00000000-0000-4000-8000-000000000001","components":{"health":{"hp":7}}}
    \\]}
;

/// A prefab of one entity, its root: a map collided and a light, in the engine's components — nothing a
/// manager with no GPU cannot load.
pub const prefab_bytes =
    \\{"format":"egg9.scene2d","version":2,"entities":[
    \\  {"uuid":"00000000-0000-4000-8000-000000000002","components":{
    \\    "tilemap_collider":{"map":"5b1e0c3a-7d2f-4a6b-8c9d-0e1f2a3b4c5d"},
    \\    "light":{"intensity":2}}}
    \\]}
;

/// A scene of two instances of that prefab: one taking everything from it, one overriding its light.
pub const placed_bytes =
    \\{"format":"egg9.scene2d","version":2,"entities":[
    \\  {"uuid":"00000000-0000-4000-8000-000000000011","components":{"tag":"first",
    \\    "prefab":"3c4d5e6f-7a8b-4c9d-8e0f-1a2b3c4d5e6f","transform":{"position":{"x":1,"y":0,"z":0}}}},
    \\  {"uuid":"00000000-0000-4000-8000-000000000012","components":{"tag":"second",
    \\    "prefab":"3c4d5e6f-7a8b-4c9d-8e0f-1a2b3c4d5e6f","transform":{"position":{"x":2,"y":0,"z":0}},
    \\    "light":{"intensity":5}}}
    \\]}
;

/// An animator of one state, in the engine's format: what an entity's sprite would be animated by.
pub const animator_bytes =
    \\{"format":"egg9.animator","version":1,"states":[{"name":"spin","speed":1}],"parameters":[],"transitions":[]}
;

/// A scene whose one entity is tagged but placed nowhere, which the engine's load refuses.
pub const nowhere_bytes =
    \\{"format":"egg9.scene2d","version":2,"entities":[
    \\  {"uuid":"00000000-0000-4000-8000-000000000021","components":{"tag":"nowhere"}}
    \\]}
;

/// A scene with a light on the screen layer, which only the world has: the engine's load refuses it.
pub const lit_hud_bytes =
    \\{"format":"egg9.scene2d","version":2,"entities":[
    \\  {"uuid":"00000000-0000-4000-8000-000000000031","components":{"tag":"hud",
    \\    "transform":{"position":{"x":0,"y":0,"z":0}},"screen_anchor":{},"light":{"intensity":1}}}
    \\]}
;

/// A 3D scene, which a 2D scene's load refuses as of another kind.
pub const deep_bytes =
    \\{"format":"egg9.scene3d","version":2,"entities":[
    \\  {"uuid":"00000000-0000-4000-8000-000000000041","components":{"tag":"crate"}}
    \\]}
;

/// A collision mesh: a unit quad on y = 0 facing up, two triangles under a root with a leaf each, its
/// diagonal not a real edge.
pub const slab_parts: asset.CollisionMeshLayout.Parts = .{
    .positions = &.{ .{ 0, 0, 0 }, .{ 0, 0, 1 }, .{ 1, 0, 1 }, .{ 1, 0, 0 } },
    .triangles = &.{ .{ 0, 2, 1 }, .{ 0, 3, 2 } },
    .nodes = &.{
        .{ .min = .{ 0, 0, 0 }, .max = .{ 1, 0, 1 }, .first = 2, .count = 0 },
        .{ .min = .{ 0, 0, 0 }, .max = .{ 1, 0, 1 }, .first = 0, .count = 1 },
        .{ .min = .{ 0, 0, 0 }, .max = .{ 1, 0, 1 }, .first = 1, .count = 1 },
    },
    .edges = &.{ 0b110, 0b011 },
};

/// A mesh: a unit square on z = 0, two triangles of one submesh.
pub const quad_positions: []const [3]f32 = &.{ .{ 0, 0, 0 }, .{ 1, 0, 0 }, .{ 1, 1, 0 }, .{ 0, 1, 0 } };
pub const quad_indices: []const u32 = &.{ 0, 1, 2, 2, 3, 0 };

/// A scene of one entity playing the sound `chirp` from where it is.
pub const chiming_bytes =
    \\{"format":"egg9.scene2d","version":2,"entities":[
    \\  {"uuid":"00000000-0000-4000-8000-000000000051","components":{"tag":"bell",
    \\    "transform":{"position":{"x":0,"y":0,"z":0}},"source":{"sound":"1b8c9d0e-f2a3-4b4c-9d5e-7f8091a2b3c4","looping":true}}}
    \\]}
;

/// A scene whose one source is louder than the mixer plays, which the engine's load refuses.
pub const shrill_bytes =
    \\{"format":"egg9.scene2d","version":2,"entities":[
    \\  {"uuid":"00000000-0000-4000-8000-000000000061","components":{"tag":"siren",
    \\    "transform":{"position":{"x":0,"y":0,"z":0}},"source":{"sound":"1b8c9d0e-f2a3-4b4c-9d5e-7f8091a2b3c4","volume":2000}}}
    \\]}
;

/// A sound: a tenth of a second of mono frames at 8 kHz, every sample half of full scale.
pub const chirp_samples: [800]i16 = @splat(16384);
/// The same sound in stereo, every sample a quarter of full scale: what a later build may make of it.
pub const chirp_stereo_samples: [1600]i16 = @splat(8192);

pub const tilemap_bytes =
    \\{"format":"egg9.tilemap","version":1,"atlas":"00000000-0000-4000-8000-0000000000a1","width":2,"height":1,
    \\ "palette":[{"sprite":"ground","solid":true}],"cells":[1,0]}
;

/// A rig of two bones, a slot on the second showing its one part.
pub const knight_bytes =
    \\{"format":"egg9.rig","version":1,"bones":[{"name":"root"},{"name":"arm","parent":"root","length":20}],
    \\ "slots":[{"name":"hand","bone":"arm","attachment":"sword"}],
    \\ "attachments":[{"name":"sword","atlas":"00000000-0000-4000-8000-0000000000a1","sprite":"sword"}]}
;

/// A clip of that rig: its arm swung, and a hit.
pub const knight_swing_bytes =
    \\{"format":"egg9.rig_clip","version":1,"rig":"5c6d7e8f-9a0b-4c1d-8e2f-3a4b5c6d7e8f","duration":0.5,
    \\ "bones":[{"bone":"arm","rotate":[{"time":0,"angle":0},{"time":0.25,"angle":-90}]}],
    \\ "events":[{"time":0.2,"name":"hit"}]}
;

const registry_json =
    \\[{"name":"demo","uuid":"8a6f2c1e-3b4d-4e5f-9a0b-1c2d3e4f5a6b","source_path":"scenes/demo.json","metadata":{"scene":{}}},
    \\ {"name":"ground","uuid":"5b1e0c3a-7d2f-4a6b-8c9d-0e1f2a3b4c5d","source_path":"tilemaps/ground.json","metadata":{"tilemap":{}}},
    \\ {"name":"knight","uuid":"5c6d7e8f-9a0b-4c1d-8e2f-3a4b5c6d7e8f","source_path":"rigs/knight.json","metadata":{"rig":{}}},
    \\ {"name":"knight_swing","uuid":"6d7e8f9a-0b1c-4d2e-9f3a-4b5c6d7e8f9a","source_path":"rigs/knight_swing.json","metadata":{"rig_clip":{}}},
    \\ {"name":"coin","uuid":"3c4d5e6f-7a8b-4c9d-8e0f-1a2b3c4d5e6f","source_path":"prefabs/coin.json","metadata":{"prefab":{}}},
    \\ {"name":"placed","uuid":"6d7e8f90-1a2b-4c3d-8e4f-5a6b7c8d9e0f","source_path":"scenes/placed.json","metadata":{"scene":{}}},
    \\ {"name":"spinner","uuid":"7e8f9a0b-2c3d-4e4f-9a5b-6c7d8e9f0a1b","source_path":"animators/spinner.json","metadata":{"animator":{}}},
    \\ {"name":"nowhere","uuid":"9b0c1d2e-3f4a-4b5c-8d6e-7f8091a2b3c4","source_path":"scenes/nowhere.json","metadata":{"scene":{}}},
    \\ {"name":"lit_hud","uuid":"a1b2c3d4-e5f6-4a7b-8c9d-0e1f2a3b4c5d","source_path":"scenes/lit_hud.json","metadata":{"scene":{}}},
    \\ {"name":"deep","uuid":"125634c3-1ad7-4c28-815f-b35cf71f011f","source_path":"scenes/deep.json","metadata":{"scene":{}}},
    \\ {"name":"tint","uuid":"b2c3d4e5-f6a7-4b8c-9d0e-1f2a3b4c5d6e","source_path":"shaders/tint.spv","metadata":{"shader":{"stage":"fragment"}}},
    \\ {"name":"slab","uuid":"c3d4e5f6-a7b8-4c9d-8e0f-2a3b4c5d6e7f","source_path":"models/slab.glb","metadata":{"collision_mesh":{}}},
    \\ {"name":"warped","uuid":"d4e5f6a7-b8c9-4d0e-9f1a-3b4c5d6e7f80","source_path":"models/warped.glb","metadata":{"collision_mesh":{}}},
    \\ {"name":"quad","uuid":"e5f6a7b8-c9d0-4e1f-8a2b-4c5d6e7f8091","source_path":"models/quad.glb","metadata":{"mesh":{}}},
    \\ {"name":"torn","uuid":"f6a7b8c9-d0e1-4f2a-9b3c-5d6e7f8091a2","source_path":"models/torn.glb","metadata":{"mesh":{}}},
    \\ {"name":"chunked","uuid":"0a7b8c9d-e1f2-4a3b-8c4d-6e7f8091a2b3","source_path":"models/chunked.glb","metadata":{"mesh":{}}},
    \\ {"name":"chirp","uuid":"1b8c9d0e-f2a3-4b4c-9d5e-7f8091a2b3c4","source_path":"sounds/chirp.wav","metadata":{"sound":{}}},
    \\ {"name":"cracked","uuid":"2c9d0e1f-a3b4-4c5d-8e6f-8091a2b3c4d5","source_path":"sounds/cracked.wav","metadata":{"sound":{}}},
    \\ {"name":"chiming","uuid":"3d0e1f2a-b4c5-4d6e-9f70-91a2b3c4d5e6","source_path":"scenes/chiming.json","metadata":{"scene":{}}},
    \\ {"name":"shrill","uuid":"4e1f2a3b-c5d6-4e7f-8a81-a2b3c4d5e6f7","source_path":"scenes/shrill.json","metadata":{"scene":{}}}]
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
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "scenes/nowhere.json", .data = nowhere_bytes });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "scenes/lit_hud.json", .data = lit_hud_bytes });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "scenes/deep.json", .data = deep_bytes });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "scenes/chiming.json", .data = chiming_bytes });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "scenes/shrill.json", .data = shrill_bytes });
    try tmp.dir.createDirPath(std.testing.io, "tilemaps");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "tilemaps/ground.json", .data = tilemap_bytes });
    try tmp.dir.createDirPath(std.testing.io, "rigs");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "rigs/knight.json", .data = knight_bytes });
    try tmp.dir.createDirPath(std.testing.io, "rig_clips");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "rig_clips/knight_swing.json", .data = knight_swing_bytes });
    try tmp.dir.createDirPath(std.testing.io, "prefabs");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "prefabs/coin.json", .data = prefab_bytes });
    try tmp.dir.createDirPath(std.testing.io, "animators");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "animators/spinner.json", .data = animator_bytes });
    try tmp.dir.createDirPath(std.testing.io, "collision_meshes");
    try writeCollisionMesh(arena, tmp, "slab", slab_parts);
    // The same quad with a triangle naming a corner it lacks: refused by the format's name.
    var warped = slab_parts;
    warped.triangles = &.{ .{ 0, 2, 1 }, .{ 0, 3, 4 } };
    try writeCollisionMesh(arena, tmp, "warped", warped);
    try writeMesh(arena, tmp, "meshes", "quad", quad_positions, quad_indices, null);
    // The same square with a triangle naming a vertex it lacks: refused by the format's name.
    try writeMesh(arena, tmp, "meshes", "torn", quad_positions, &.{ 0, 1, 2, 2, 3, 4 }, null);
    // The same square cut into one cluster of its four vertices, whose indices follow its own.
    try writeMesh(arena, tmp, "meshes", "chunked", quad_positions, quad_indices, .{
        .vertices = &.{ 0, 1, 2, 3 },
        .clusters = &.{.{ .bounds = .{ 0.5, 0.5, 0, 1 }, .sphere = .{ 0.5, 0.5, 0, 1 }, .parent_sphere = .{ 0.5, 0.5, 0, 1 }, .deviation = 0, .parent_deviation = std.math.floatMax(f32), .first_index = @intCast(quad_indices.len), .vertex_count = 4, .first_triangle = 0, .triangle_count = 2 }},
        .triangles = &.{ .{ 0, 1, 2, 0 }, .{ 2, 3, 0, 0 } },
    });
    try writeSound(arena, tmp, "sounds", "chirp", 1, 8000, &chirp_samples);
    // The same sound a sample short of the frames its header says: refused by the format's name.
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "sounds/cracked.sound", .data = blk: {
        try writeSound(arena, tmp, "sounds", "cracked", 1, 8000, &chirp_samples);
        const whole = try tmp.dir.readFileAlloc(std.testing.io, "sounds/cracked.sound", arena, .unlimited);
        break :blk whole[0 .. whole.len - 2];
    } });

    return std.fs.path.join(arena, &.{ ".zig-cache", "tmp", &tmp.sub_path });
}

/// `collision_meshes/<name>.json` and its buffer `<name>.bin`, as the baker writes them.
fn writeCollisionMesh(arena: std.mem.Allocator, tmp: *std.testing.TmpDir, name: []const u8, parts: asset.CollisionMeshLayout.Parts) !void {
    var buffer: std.Io.Writer.Allocating = .init(arena);
    try asset.CollisionMeshLayout.writeBuffer(parts, &buffer.writer);
    const layout: asset.CollisionMeshLayout = .{
        .buffer = try std.fmt.allocPrint(arena, "{s}.bin", .{name}),
        .vertex_count = @intCast(parts.positions.len),
        .triangle_count = @intCast(parts.triangles.len),
        .node_count = @intCast(parts.nodes.len),
        .bounds = .{ .min = parts.nodes[0].min, .max = parts.nodes[0].max },
    };
    var written: std.Io.Writer.Allocating = .init(arena);
    try layout.write(&written.writer);
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = try std.fmt.allocPrint(arena, "collision_meshes/{s}.json", .{name}), .data = written.written() });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = try std.fmt.allocPrint(arena, "collision_meshes/{s}.bin", .{name}), .data = buffer.written() });
}

/// `<directory>/<name>.sound`, as the baker writes a sound of `samples`, `channels` to a frame.
pub fn writeSound(arena: std.mem.Allocator, tmp: *std.testing.TmpDir, directory: []const u8, name: []const u8, channels: u8, rate: u32, samples: []const i16) !void {
    const bytes = try arena.alloc(u8, samples.len * 2);
    for (samples, 0..) |sample, index| std.mem.writeInt(i16, bytes[2 * index ..][0..2], sample, .little);
    const clip: asset.SoundClip = .{ .format = .pcm_s16, .channels = channels, .rate = rate, .frame_count = @intCast(samples.len / channels), .samples = bytes };
    var written: std.Io.Writer.Allocating = .init(arena);
    try clip.write(&written.writer);
    try tmp.dir.createDirPath(std.testing.io, directory);
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = try std.fmt.allocPrint(arena, "{s}/{s}.sound", .{ directory, name }), .data = written.written() });
}

/// What a mesh's clusters add to its buffer: their vertices, as indices after its own, the clusters, and
/// their triangles.
pub const Clustered = struct {
    vertices: []const u32,
    clusters: []const asset.MeshLayout.Cluster,
    triangles: []const asset.MeshLayout.ClusterTriangle,
};

/// `<directory>/<name>.json` and its buffer `<name>.bin`, as the baker writes a mesh of one submesh with no
/// textures or simpler levels, cut into `clustered`'s clusters when given.
pub fn writeMesh(arena: std.mem.Allocator, tmp: *std.testing.TmpDir, directory: []const u8, name: []const u8, positions: []const [3]f32, indices: []const u32, clustered: ?Clustered) !void {
    const vertices = try arena.alloc(asset.MeshLayout.Vertex, positions.len);
    var bounds: asset.MeshLayout.Bounds = .{ .min = @splat(std.math.inf(f32)), .max = @splat(-std.math.inf(f32)) };
    for (vertices, positions) |*vertex, position| {
        vertex.* = .{ .position = position, .u = 0, .normal = .{ 0, 0, 1 }, .v = 0, .tangent = .{ 1, 0, 0, 1 } };
        for (position, 0..) |value, axis| {
            bounds.min[axis] = @min(bounds.min[axis], value);
            bounds.max[axis] = @max(bounds.max[axis], value);
        }
    }
    const added: Clustered = clustered orelse .{ .vertices = &.{}, .clusters = &.{}, .triangles = &.{} };
    const layout: asset.MeshLayout = .{
        .buffer = try std.fmt.allocPrint(arena, "{s}.bin", .{name}),
        .vertex_count = @intCast(positions.len),
        .index_count = @intCast(indices.len + added.vertices.len),
        .cluster_count = @intCast(added.clusters.len),
        .cluster_triangle_count = @intCast(added.triangles.len),
        .bounds = bounds,
        .submeshes = try arena.dupe(asset.MeshLayout.Submesh, &.{.{
            .levels = &.{.{ .first_index = 0, .index_count = @intCast(indices.len) }},
            .clusters = if (added.clusters.len == 0) null else .{ .first = 0, .count = @intCast(added.clusters.len) },
            .material = 0,
            .bounds = bounds,
        }}),
        .materials = &.{.{}},
        .textures = &.{},
    };
    var written: std.Io.Writer.Allocating = .init(arena);
    try layout.write(&written.writer);
    try tmp.dir.createDirPath(std.testing.io, directory);
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = try std.fmt.allocPrint(arena, "{s}/{s}.json", .{ directory, name }), .data = written.written() });
    const buffer = try std.mem.concat(arena, u8, &.{ std.mem.sliceAsBytes(vertices), std.mem.sliceAsBytes(indices), std.mem.sliceAsBytes(added.vertices), std.mem.sliceAsBytes(added.clusters), std.mem.sliceAsBytes(added.triangles) });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = try std.fmt.allocPrint(arena, "{s}/{s}.bin", .{ directory, name }), .data = buffer });
}

/// A build after the first: every artifact written again into `directory`, as a default build's land in a
/// new directory whenever one changes, the demo scene's and the tilemap's as given and the rest as they
/// were, and the manifest rewritten to name them there.
pub fn rebuildArtifactRoot(arena: std.mem.Allocator, tmp: *std.testing.TmpDir, directory: []const u8, scene: []const u8, tilemap: []const u8) !void {
    const registry = try asset.Registry.parse(arena, registry_json);
    const manifest = try asset.Manifest.fromRegistry(arena, registry, directory);
    var manifest_out: std.Io.Writer.Allocating = .init(arena);
    try manifest.write(&manifest_out.writer);

    const io = std.testing.io;
    try tmp.dir.createDirPath(io, try std.fmt.allocPrint(arena, "{s}/scenes", .{directory}));
    try tmp.dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(arena, "{s}/scenes/demo.json", .{directory}), .data = scene });
    try tmp.dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(arena, "{s}/scenes/placed.json", .{directory}), .data = placed_bytes });
    try tmp.dir.createDirPath(io, try std.fmt.allocPrint(arena, "{s}/tilemaps", .{directory}));
    try tmp.dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(arena, "{s}/tilemaps/ground.json", .{directory}), .data = tilemap });
    try tmp.dir.createDirPath(io, try std.fmt.allocPrint(arena, "{s}/prefabs", .{directory}));
    try tmp.dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(arena, "{s}/prefabs/coin.json", .{directory}), .data = prefab_bytes });
    try tmp.dir.writeFile(io, .{ .sub_path = asset.manifest_file_name, .data = manifest_out.written() });
}

/// A prefab of two entities: a root with a shape, and a `flame` under it, a light.
pub const torch_bytes =
    \\{"format":"egg9.scene2d","version":2,"entities":[
    \\  {"uuid":"00000000-0000-4000-8000-0000000000f0","components":{"shape":{"kind":{"rectangle":{"size":{"x":1,"y":1}}},"color":{"r":1,"g":1,"b":1,"a":1},"outline":null,"unlit":false}}},
    \\  {"uuid":"00000000-0000-4000-8000-0000000000f1","components":{"tag":"flame","parent":"00000000-0000-4000-8000-0000000000f0",
    \\    "transform":{"position":{"x":0,"y":0.5,"z":0}},"light":{"color":{"r":1,"g":1,"b":1,"a":1},"intensity":2,"kind":{"point":{"radius":3,"falloff":2,"height":1}}}}}
    \\]}
;

/// A prefab nesting the torch: a root, and a `torch` under it that is the torch, its flame overridden.
pub const lamp_bytes =
    \\{"format":"egg9.scene2d","version":2,"entities":[
    \\  {"uuid":"00000000-0000-4000-8000-0000000000e0","components":{}},
    \\  {"uuid":"00000000-0000-4000-8000-0000000000e1","components":{"tag":"torch","parent":"00000000-0000-4000-8000-0000000000e0",
    \\    "prefab":"4e5f6a7b-8c9d-4e0f-9a1b-2c3d4e5f6a7b","transform":{"position":{"x":1,"y":0,"z":0}}}},
    \\  {"uuid":"00000000-0000-4000-8000-0000000000e2","components":{
    \\    "override_entry":{"instance":"00000000-0000-4000-8000-0000000000e1","path":["00000000-0000-4000-8000-0000000000f1"]},
    \\    "light":{"color":{"r":1,"g":1,"b":1,"a":1},"intensity":5,"kind":{"point":{"radius":3,"falloff":2,"height":1}}}}}
    \\]}
;

/// A scene of one lamp, the scene overriding its torch's flame's color over the lamp's override.
pub const lamps_bytes =
    \\{"format":"egg9.scene2d","version":2,"entities":[
    \\  {"uuid":"00000000-0000-4000-8000-000000000021","components":{"tag":"lamp","prefab":"5f6a7b8c-9d0e-4f1a-8b2c-3d4e5f6a7b8c",
    \\    "transform":{"position":{"x":10,"y":0,"z":0}}}},
    \\  {"uuid":"00000000-0000-4000-8000-000000000022","components":{
    \\    "override_entry":{"instance":"00000000-0000-4000-8000-000000000021","path":["00000000-0000-4000-8000-0000000000e1","00000000-0000-4000-8000-0000000000f1"]},
    \\    "light":{"color":{"r":1,"g":0,"b":0,"a":1},"intensity":7,"kind":{"point":{"radius":3,"falloff":2,"height":1}}}}}
    \\]}
;

const nested_registry_json =
    \\[{"name":"torch","uuid":"4e5f6a7b-8c9d-4e0f-9a1b-2c3d4e5f6a7b","source_path":"prefabs/torch.json","metadata":{"prefab":{}}},
    \\ {"name":"lamp","uuid":"5f6a7b8c-9d0e-4f1a-8b2c-3d4e5f6a7b8c","source_path":"prefabs/lamp.json","metadata":{"prefab":{}}},
    \\ {"name":"lamps","uuid":"6a7b8c9d-0e1f-4a2b-9c3d-4e5f6a7b8c9d","source_path":"scenes/lamps.json","metadata":{"scene":{}}}]
;

/// An artifact root of a scene of a nested prefab's instance: the lamp, nesting the torch. Returns its
/// path, as `makeArtifactRoot` does.
pub fn makeNestedArtifactRoot(arena: std.mem.Allocator, tmp: *std.testing.TmpDir) ![]const u8 {
    const registry = try asset.Registry.parse(arena, nested_registry_json);
    const manifest = try asset.Manifest.fromRegistry(arena, registry, null);
    var manifest_out: std.Io.Writer.Allocating = .init(arena);
    try manifest.write(&manifest_out.writer);
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = asset.manifest_file_name, .data = manifest_out.written() });
    try tmp.dir.createDirPath(std.testing.io, "prefabs");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "prefabs/torch.json", .data = torch_bytes });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "prefabs/lamp.json", .data = lamp_bytes });
    try tmp.dir.createDirPath(std.testing.io, "scenes");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "scenes/lamps.json", .data = lamps_bytes });
    return std.fs.path.join(arena, &.{ ".zig-cache", "tmp", &tmp.sub_path });
}

pub const torch: asset.PrefabHandle = .fromInt(0x4e5f6a7b_8c9d_4e0f_9a1b_2c3d4e5f6a7b);
pub const lamp: asset.PrefabHandle = .fromInt(0x5f6a7b8c_9d0e_4f1a_8b2c_3d4e5f6a7b8c);
pub const lamps: asset.SceneHandle = .fromInt(0x6a7b8c9d_0e1f_4a2b_9c3d_4e5f6a7b8c9d);

pub const demo: asset.SceneHandle = .fromInt(0x8a6f2c1e_3b4d_4e5f_9a0b_1c2d3e4f5a6b);

pub const ground: asset.TilemapHandle = .fromInt(0x5b1e0c3a_7d2f_4a6b_8c9d_0e1f2a3b4c5d);

pub const coin: asset.PrefabHandle = .fromInt(0x3c4d5e6f_7a8b_4c9d_8e0f_1a2b3c4d5e6f);

/// `knight_bytes`, a rig.
pub const knight: asset.RigHandle = .fromInt(0x5c6d7e8f_9a0b_4c1d_8e2f_3a4b5c6d7e8f);
/// `knight_swing_bytes`, a clip of `knight`.
pub const knight_swing: asset.RigClipHandle = .fromInt(0x6d7e8f9a_0b1c_4d2e_9f3a_4b5c6d7e8f9a);

pub const placed: asset.SceneHandle = .fromInt(0x6d7e8f90_1a2b_4c3d_8e4f_5a6b7c8d9e0f);

pub const nowhere: asset.SceneHandle = .fromInt(0x9b0c1d2e_3f4a_4b5c_8d6e_7f8091a2b3c4);

pub const lit_hud: asset.SceneHandle = .fromInt(0xa1b2c3d4_e5f6_4a7b_8c9d_0e1f2a3b4c5d);
/// `deep_bytes`: a 3D scene.
pub const deep: asset.SceneHandle = .fromInt(0x125634c3_1ad7_4c28_815f_b35cf71f011f);

/// A shader the manifest names and no file holds: a test writes the artifact it needs.
pub const tint: asset.ShaderHandle = .fromInt(0xb2c3d4e5_f6a7_4b8c_9d0e_1f2a3b4c5d6e);

/// `shrill_bytes`: a scene whose one source is too loud.
pub const shrill: asset.SceneHandle = .fromInt(0x4e1f2a3b_c5d6_4e7f_8a81_a2b3c4d5e6f7);
/// `chiming_bytes`: a scene whose one entity plays `chirp`.
pub const chiming: asset.SceneHandle = .fromInt(0x3d0e1f2a_b4c5_4d6e_9f70_91a2b3c4d5e6);
/// `chirp_samples`, a sound.
pub const chirp: asset.SoundHandle = .fromInt(0x1b8c9d0e_f2a3_4b4c_9d5e_7f8091a2b3c4);
/// A sound whose file is a sample short.
pub const cracked: asset.SoundHandle = .fromInt(0x2c9d0e1f_a3b4_4c5d_8e6f_8091a2b3c4d5);

pub const spinner: asset.AnimatorHandle = .fromInt(0x7e8f9a0b_2c3d_4e4f_9a5b_6c7d8e9f0a1b);

//! The game's assets by name, read from its registry: what the inspector's pickers and the Assets panel
//! list, how a handle in the scene is shown as something a person recognizes, and where each entry's
//! source file is. It holds the registry's directory, which every entry's source path is relative to.
//!
//! **The registry, not the manifest or the asset manager.** A handle is a uuid, and only the
//! registry — the hand-authored source list — says what each one is called; the manifest a build
//! installs maps uuids to artifact files and knows no names. The application reads it again, in place,
//! whenever the file changes and after the editor registers something (`Application.reloadRegistry`).

const std = @import("std");
const engine = @import("egg-9");
const asset = @import("asset");

const log = std.log.scoped(.editor);

const RegistryIndex = @This();

pub fn Named(comptime Handle: type) type {
    return struct {
        name: [:0]const u8,
        handle: Handle,
        /// Relative to the registry's directory, as the registry stores it.
        /// Zero-terminated, so it can be shown as it is.
        source_path: [:0]const u8,
    };
}

pub const Texture = Named(engine.asset.TextureHandle);
pub const Atlas = Named(engine.asset.AtlasHandle);
pub const Tilemap = Named(engine.asset.TilemapHandle);
/// A scene, and where its collections file is if it has one (`asset.Collections`).
pub const Scene = struct {
    name: [:0]const u8,
    handle: engine.asset.SceneHandle,
    source_path: [:0]const u8,
    /// Relative to the registry's directory, as `source_path` is.
    collections: ?[:0]const u8 = null,
};
pub const Prefab = Named(engine.asset.PrefabHandle);
pub const Font = Named(engine.asset.FontHandle);
pub const Animator = Named(engine.asset.AnimatorHandle);
pub const Mesh = Named(engine.asset.MeshHandle);
pub const CollisionMesh = Named(engine.asset.CollisionMeshHandle);
pub const Sound = Named(engine.asset.SoundHandle);
pub const Rig = Named(asset.RigHandle);
pub const RigClip = Named(asset.RigClipHandle);

arena: std.heap.ArenaAllocator,
/// The registry's directory, which every entry's `source_path` is relative to (`makeSourcePath`).
directory: []const u8 = ".",
/// By name, so a picker lists them in an order a person can scan: what a backdrop's texture is picked
/// from.
textures: []const Texture = &.{},
/// By name, so a picker lists them in an order a person can scan.
atlases: []const Atlas = &.{},
tilemaps: []const Tilemap = &.{},
/// What the editor reads to know which registered scene it is editing (`findBySource`), so it can
/// serve its edits under that scene's handle to the game it plays.
scenes: []const Scene = &.{},
/// By name: what the Assets panel offers to place, and the `prefab` field's picker.
prefabs: []const Prefab = &.{},
/// By name: what the Assets panel offers to write with, and a text's `font` field's picker.
fonts: []const Font = &.{},
/// By name: an animation's `animator` field's picker.
animators: []const Animator = &.{},
/// By name: what the Assets panel offers to place in a 3D scene, and a mesh's `mesh` field's picker.
meshes: []const Mesh = &.{},
/// By name: what a static body's mesh shape is picked from.
collision_meshes: []const CollisionMesh = &.{},
/// By name: what the Assets panel offers to preview, and a source's `sound` field's picker.
sounds: []const Sound = &.{},
/// By name: what a rig field is picked from.
rigs: []const Rig = &.{},
/// By name: what a rig clip field is picked from.
rig_clips: []const RigClip = &.{},

/// The directory the source paths of the registry at `registry_path` are relative to: the one it is
/// in (`src/assets/CLAUDE.md`, one anchor).
pub fn anchor(registry_path: []const u8) []const u8 {
    return std.fs.path.dirname(registry_path) orelse ".";
}

/// The registry at `registry_path` as an index, or one with no entries — with a warning, since the
/// editor still edits without names, showing uuids where they would be, and still finds sources
/// beside the registry. Out of memory is `error.OutOfMemory`, never an index with no entries.
pub fn read(allocator: std.mem.Allocator, io: std.Io, registry_path: []const u8) std.mem.Allocator.Error!RegistryIndex {
    const bytes = std.Io.Dir.cwd().readFileAlloc(io, registry_path, allocator, .limited(asset.max_source_bytes)) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => {
            log.warn("{s}: {t}; assets are shown by uuid", .{ registry_path, err });
            return .unnamed(allocator, registry_path);
        },
    };
    defer allocator.free(bytes);
    return RegistryIndex.parse(allocator, anchor(registry_path), bytes) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => {
            log.warn("{s}: {t}; assets are shown by uuid", .{ registry_path, err });
            return .unnamed(allocator, registry_path);
        },
    };
}

/// No entries, its sources beside the registry at `registry_path`.
fn unnamed(allocator: std.mem.Allocator, registry_path: []const u8) RegistryIndex {
    var registry_index: RegistryIndex = .empty(allocator);
    registry_index.directory = registry_index.arena.allocator().dupe(u8, anchor(registry_path)) catch ".";
    return registry_index;
}

/// Nothing to pick from: the editor still runs, showing handles as uuids.
pub fn empty(allocator: std.mem.Allocator) RegistryIndex {
    return .{ .arena = .init(allocator) };
}

/// The registry `registry_bytes`, whose entries' sources are relative to `directory`.
pub fn parse(allocator: std.mem.Allocator, directory: []const u8, registry_bytes: []const u8) asset.Registry.ParseError!RegistryIndex {
    var registry_index: RegistryIndex = .empty(allocator);
    errdefer registry_index.deinit();
    const arena = registry_index.arena.allocator();
    registry_index.directory = try arena.dupe(u8, directory);
    const registry = try asset.Registry.parse(arena, registry_bytes);
    var textures: std.ArrayList(Texture) = .empty;
    var atlases: std.ArrayList(Atlas) = .empty;
    var tilemaps: std.ArrayList(Tilemap) = .empty;
    var scenes: std.ArrayList(Scene) = .empty;
    var prefabs: std.ArrayList(Prefab) = .empty;
    var fonts: std.ArrayList(Font) = .empty;
    var animators: std.ArrayList(Animator) = .empty;
    var meshes: std.ArrayList(Mesh) = .empty;
    var collision_meshes: std.ArrayList(CollisionMesh) = .empty;
    var sounds: std.ArrayList(Sound) = .empty;
    var rigs: std.ArrayList(Rig) = .empty;
    var rig_clips: std.ArrayList(RigClip) = .empty;
    for (registry.entries.items) |entry| {
        // Copied, both: a parsed string may point into `registry_bytes`, which the caller frees.
        const name = try arena.dupeSentinel(u8, entry.name, 0);
        const source_path = try arena.dupeSentinel(u8, entry.source_path, 0);
        switch (entry.handle()) {
            .texture => |handle| try textures.append(arena, .{ .name = name, .handle = handle, .source_path = source_path }),
            .atlas => |handle| try atlases.append(arena, .{ .name = name, .handle = handle, .source_path = source_path }),
            .tilemap => |handle| try tilemaps.append(arena, .{ .name = name, .handle = handle, .source_path = source_path }),
            .scene => |handle| try scenes.append(arena, .{
                .name = name,
                .handle = handle,
                .source_path = source_path,
                .collections = if (entry.metadata.scene.collections) |collections| try arena.dupeSentinel(u8, collections, 0) else null,
            }),
            .prefab => |handle| try prefabs.append(arena, .{ .name = name, .handle = handle, .source_path = source_path }),
            .font => |handle| try fonts.append(arena, .{ .name = name, .handle = handle, .source_path = source_path }),
            .animator => |handle| try animators.append(arena, .{ .name = name, .handle = handle, .source_path = source_path }),
            .mesh => |handle| try meshes.append(arena, .{ .name = name, .handle = handle, .source_path = source_path }),
            .collision_mesh => |handle| try collision_meshes.append(arena, .{ .name = name, .handle = handle, .source_path = source_path }),
            .sound => |handle| try sounds.append(arena, .{ .name = name, .handle = handle, .source_path = source_path }),
            .rig => |handle| try rigs.append(arena, .{ .name = name, .handle = handle, .source_path = source_path }),
            .rig_clip => |handle| try rig_clips.append(arena, .{ .name = name, .handle = handle, .source_path = source_path }),
            else => {},
        }
    }
    std.mem.sort(Texture, textures.items, {}, byName(Texture));
    std.mem.sort(Atlas, atlases.items, {}, byName(Atlas));
    std.mem.sort(Tilemap, tilemaps.items, {}, byName(Tilemap));
    std.mem.sort(Prefab, prefabs.items, {}, byName(Prefab));
    std.mem.sort(Font, fonts.items, {}, byName(Font));
    std.mem.sort(Animator, animators.items, {}, byName(Animator));
    std.mem.sort(Mesh, meshes.items, {}, byName(Mesh));
    std.mem.sort(CollisionMesh, collision_meshes.items, {}, byName(CollisionMesh));
    std.mem.sort(Sound, sounds.items, {}, byName(Sound));
    std.mem.sort(Rig, rigs.items, {}, byName(Rig));
    std.mem.sort(RigClip, rig_clips.items, {}, byName(RigClip));
    registry_index.textures = textures.items;
    registry_index.atlases = atlases.items;
    registry_index.tilemaps = tilemaps.items;
    registry_index.scenes = scenes.items;
    registry_index.prefabs = prefabs.items;
    registry_index.fonts = fonts.items;
    registry_index.animators = animators.items;
    registry_index.meshes = meshes.items;
    registry_index.collision_meshes = collision_meshes.items;
    registry_index.sounds = sounds.items;
    registry_index.rigs = rigs.items;
    registry_index.rig_clips = rig_clips.items;
    return registry_index;
}

pub fn deinit(self: *RegistryIndex) void {
    self.arena.deinit();
}

/// The first asset listed whose handle is a `Handle` — a texture, an atlas, a tilemap, a scene, a
/// prefab, a font, an animator, a mesh, a collision mesh, a sound, a rig or a rig clip, by name — or `null` when the
/// registry has none of that kind.
pub fn findFirst(self: *const RegistryIndex, comptime Handle: type) ?Handle {
    const entries = if (Handle == engine.asset.TextureHandle)
        self.textures
    else if (Handle == engine.asset.AtlasHandle)
        self.atlases
    else if (Handle == engine.asset.TilemapHandle)
        self.tilemaps
    else if (Handle == engine.asset.SceneHandle)
        self.scenes
    else if (Handle == engine.asset.PrefabHandle)
        self.prefabs
    else if (Handle == engine.asset.FontHandle)
        self.fonts
    else if (Handle == engine.asset.AnimatorHandle)
        self.animators
    else if (Handle == engine.asset.MeshHandle)
        self.meshes
    else if (Handle == engine.asset.CollisionMeshHandle)
        self.collision_meshes
    else if (Handle == engine.asset.SoundHandle)
        self.sounds
    else if (Handle == asset.RigHandle)
        self.rigs
    else if (Handle == asset.RigClipHandle)
        self.rig_clips
    else
        @compileError("the registry index lists no " ++ @typeName(Handle));
    return if (entries.len > 0) entries[0].handle else null;
}

/// Whether the index lists assets whose handle is a `T` (`findFirst`).
pub fn isListed(comptime T: type) bool {
    return T == engine.asset.TextureHandle or T == engine.asset.AtlasHandle or T == engine.asset.TilemapHandle or T == engine.asset.SceneHandle or
        T == engine.asset.PrefabHandle or T == engine.asset.FontHandle or T == engine.asset.AnimatorHandle or T == engine.asset.MeshHandle or
        T == engine.asset.CollisionMeshHandle or T == engine.asset.SoundHandle or T == asset.RigHandle or T == asset.RigClipHandle;
}

/// The entry for `handle`, or `null` for one the registry does not have — a scene naming an asset
/// since removed.
pub fn find(comptime Entry: type, entries: []const Entry, handle: @FieldType(Entry, "handle")) ?Entry {
    for (entries) |entry| if (entry.handle.eql(handle)) return entry;
    return null;
}

/// Where an entry's source is, as a path from the working directory: its `source_path` read from the
/// registry's directory, as the registry means it. Caller owns the path.
pub fn makeSourcePath(self: *const RegistryIndex, allocator: std.mem.Allocator, source_path: []const u8) std.mem.Allocator.Error![]u8 {
    return std.fs.path.join(allocator, &.{ self.directory, source_path });
}

/// The entry of `entries` whose source file is `path`, however either is spelled — or `null` when no
/// entry is that file.
pub fn findBySource(self: *const RegistryIndex, comptime Entry: type, allocator: std.mem.Allocator, entries: []const Entry, path: []const u8) std.mem.Allocator.Error!?Entry {
    const wanted = try std.fs.path.resolve(allocator, &.{path});
    defer allocator.free(wanted);
    for (entries) |entry| {
        const source = try std.fs.path.resolve(allocator, &.{ self.directory, entry.source_path });
        defer allocator.free(source);
        if (std.mem.eql(u8, source, wanted)) return entry;
    }
    return null;
}

fn byName(comptime Entry: type) fn (void, Entry, Entry) bool {
    return struct {
        fn lessThan(_: void, a: Entry, b: Entry) bool {
            return std.mem.lessThan(u8, a.name, b.name);
        }
    }.lessThan;
}

test "a registry that cannot be read names nothing, and its sources are still beside it" {
    // What the editor writes next to a registry it could not read — a new scene, a prefab — goes into
    // the project, not the working directory. Not read is a warning.
    const log_level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = log_level;
    var registry_index = try read(std.testing.allocator, std.testing.io, "/nowhere/game/assets/registry.json");
    defer registry_index.deinit();
    try std.testing.expectEqual(@as(usize, 0), registry_index.scenes.len);
    const path = try registry_index.makeSourcePath(std.testing.allocator, "scenes/new.json");
    defer std.testing.allocator.free(path);
    const expected = try std.fs.path.join(std.testing.allocator, &.{ "/nowhere/game/assets", "scenes/new.json" });
    defer std.testing.allocator.free(expected);
    try std.testing.expectEqualStrings(expected, path);
}

test "a scene is found by its source file, however the path is spelled" {
    const registry =
        \\[
        \\  { "name": "level", "uuid": "00000000-0000-4000-8000-0000000000b1", "source_path": "scenes/level.json", "metadata": { "scene": {} } },
        \\  { "name": "other", "uuid": "00000000-0000-4000-8000-0000000000b2", "source_path": "scenes/other.json", "metadata": { "scene": {} } }
        \\]
    ;
    var registry_index = try RegistryIndex.parse(std.testing.allocator, "/game/assets", registry);
    defer registry_index.deinit();
    const found = (try registry_index.findBySource(Scene, std.testing.allocator, registry_index.scenes, "/game/assets/x/../scenes/level.json")).?;
    try std.testing.expectEqualStrings("level", found.name);
    try std.testing.expect(try registry_index.findBySource(Scene, std.testing.allocator, registry_index.scenes, "/elsewhere/scenes/level.json") == null);
    const source = try registry_index.makeSourcePath(std.testing.allocator, found.source_path);
    defer std.testing.allocator.free(source);
    try std.testing.expectEqualStrings("/game/assets/scenes/level.json", source);
}

test "atlases, tilemaps, prefabs, fonts, meshes, collision meshes, sounds, rigs and rig clips are listed by name, and nothing else" {
    const registry =
        \\[
        \\  { "name": "tiles", "uuid": "00000000-0000-4000-8000-0000000000a1", "source_path": "atlases/tiles.json", "metadata": { "atlas": { "color_space": "srgb" } } },
        \\  { "name": "hero", "uuid": "59872d1c-8aad-4abd-8757-748038857e51", "source_path": "textures/hero.png", "metadata": { "texture": { "color_space": "srgb" } } },
        \\  { "name": "props", "uuid": "00000000-0000-4000-8000-0000000000a2", "source_path": "atlases/props.json", "metadata": { "atlas": { "color_space": "srgb" } } },
        \\  { "name": "ground", "uuid": "00000000-0000-4000-8000-0000000000a3", "source_path": "tilemaps/ground.json", "metadata": { "tilemap": {} } },
        \\  { "name": "crate", "uuid": "00000000-0000-4000-8000-0000000000a4", "source_path": "prefabs/crate.json", "metadata": { "prefab": {} } },
        \\  { "name": "coin", "uuid": "00000000-0000-4000-8000-0000000000a5", "source_path": "prefabs/coin.json", "metadata": { "prefab": {} } },
        \\  { "name": "inter", "uuid": "00000000-0000-4000-8000-0000000000a6", "source_path": "fonts/Inter-Regular.ttf", "metadata": { "font": {} } },
        \\  { "name": "pillar", "uuid": "00000000-0000-4000-8000-0000000000a7", "source_path": "meshes/pillar.gltf", "metadata": { "mesh": {} } },
        \\  { "name": "arch", "uuid": "00000000-0000-4000-8000-0000000000a8", "source_path": "meshes/arch.gltf", "metadata": { "mesh": {} } },
        \\  { "name": "arch_shape", "uuid": "00000000-0000-4000-8000-0000000000a9", "source_path": "meshes/arch.gltf", "metadata": { "collision_mesh": {} } },
        \\  { "name": "theme", "uuid": "00000000-0000-4000-8000-0000000000aa", "source_path": "sounds/theme.ogg", "metadata": { "sound": {} } },
        \\  { "name": "jump", "uuid": "00000000-0000-4000-8000-0000000000ab", "source_path": "sounds/jump.wav", "metadata": { "sound": {} } },
        \\  { "name": "glow", "uuid": "00000000-0000-4000-8000-0000000000ac", "source_path": "shaders/glow.frag", "metadata": { "shader": { "stage": "fragment" } } },
        \\  { "name": "knight", "uuid": "00000000-0000-4000-8000-0000000000ad", "source_path": "rigs/knight.json", "metadata": { "rig": {} } },
        \\  { "name": "knight_run", "uuid": "00000000-0000-4000-8000-0000000000ae", "source_path": "rigs/knight_run.json", "metadata": { "rig_clip": {} } },
        \\  { "name": "knight_attack", "uuid": "00000000-0000-4000-8000-0000000000af", "source_path": "rigs/knight_attack.json", "metadata": { "rig_clip": {} } }
        \\]
    ;
    // From a buffer freed straight after, as the editor reads the file: the index must hold nothing
    // that points into it. (The testing allocator overwrites what is freed.)
    const bytes = try std.testing.allocator.dupe(u8, registry);
    var registry_index = try RegistryIndex.parse(std.testing.allocator, ".", bytes);
    defer registry_index.deinit();
    std.testing.allocator.free(bytes);
    try std.testing.expectEqual(@as(usize, 2), registry_index.atlases.len);
    try std.testing.expectEqualStrings("props", registry_index.atlases[0].name);
    try std.testing.expectEqualStrings("tiles", registry_index.atlases[1].name);
    try std.testing.expectEqual(@as(usize, 1), registry_index.tilemaps.len);
    try std.testing.expectEqualStrings("tilemaps/ground.json", registry_index.tilemaps[0].source_path);
    try std.testing.expectEqual(@as(usize, 2), registry_index.prefabs.len);
    try std.testing.expectEqualStrings("coin", registry_index.prefabs[0].name);
    try std.testing.expectEqualStrings("crate", registry_index.prefabs[1].name);
    try std.testing.expectEqual(@as(usize, 1), registry_index.fonts.len);
    try std.testing.expectEqualStrings("inter", registry_index.fonts[0].name);
    try std.testing.expectEqual(@as(usize, 2), registry_index.meshes.len);
    try std.testing.expectEqualStrings("arch", registry_index.meshes[0].name);
    try std.testing.expect(registry_index.findFirst(engine.asset.MeshHandle).?.eql(try .parse("00000000-0000-4000-8000-0000000000a8")));
    // One model as a collision mesh too, listed apart.
    try std.testing.expectEqual(@as(usize, 1), registry_index.collision_meshes.len);
    try std.testing.expectEqualStrings("arch_shape", registry_index.collision_meshes[0].name);
    try std.testing.expect(registry_index.findFirst(engine.asset.CollisionMeshHandle).?.eql(try .parse("00000000-0000-4000-8000-0000000000a9")));
    // Sounds by name, each where its source is — and a shader in the registry names nothing.
    try std.testing.expectEqual(@as(usize, 2), registry_index.sounds.len);
    try std.testing.expectEqualStrings("jump", registry_index.sounds[0].name);
    try std.testing.expectEqualStrings("sounds/jump.wav", registry_index.sounds[0].source_path);
    try std.testing.expectEqualStrings("theme", registry_index.sounds[1].name);
    try std.testing.expect(registry_index.findFirst(engine.asset.SoundHandle).?.eql(try .parse("00000000-0000-4000-8000-0000000000ab")));
    try std.testing.expectEqualStrings("theme", find(Sound, registry_index.sounds, try .parse("00000000-0000-4000-8000-0000000000aa")).?.name);
    // A rig and its clips, each listed apart.
    try std.testing.expectEqual(@as(usize, 1), registry_index.rigs.len);
    try std.testing.expectEqualStrings("rigs/knight.json", registry_index.rigs[0].source_path);
    try std.testing.expectEqual(@as(usize, 2), registry_index.rig_clips.len);
    try std.testing.expectEqualStrings("knight_attack", registry_index.rig_clips[0].name);
    try std.testing.expect(registry_index.findFirst(asset.RigClipHandle).?.eql(try .parse("00000000-0000-4000-8000-0000000000af")));

    const tiles = try engine.asset.AtlasHandle.parse("00000000-0000-4000-8000-0000000000a1");
    try std.testing.expectEqualStrings("tiles", find(Atlas, registry_index.atlases, tiles).?.name);
    // The texture's uuid is in the registry, but not as an atlas.
    try std.testing.expect(find(Atlas, registry_index.atlases, try .parse("59872d1c-8aad-4abd-8757-748038857e51")) == null);
}

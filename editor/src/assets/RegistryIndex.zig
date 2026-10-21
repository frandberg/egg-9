//! The game's assets by name, read from its registry: what the inspector's pickers list, and how a
//! handle in the scene is shown as something a person recognises.
//!
//! **An index of the registry, named so** — it was `Catalog`, which said nothing of where its entries
//! come from. It owns the registry's directory too, which every entry's source path is relative to.
//!
//! **The registry, not the manifest or the asset manager.** A handle is a uuid, and only the
//! registry — the hand-authored source list — says what each one is called; the manifest a build
//! installs maps uuids to artifact files and knows no names. Read once at startup, so an asset added
//! with `asset-reg` while the editor runs appears on the next start, which is also when the build that
//! makes its artifact has run.

const std = @import("std");
const engine = @import("egg-9");
const asset = @import("asset");
const options = @import("editor_options");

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

pub const Atlas = Named(engine.asset.AtlasHandle);
pub const Tilemap = Named(engine.asset.TilemapHandle);
pub const Scene = Named(engine.asset.SceneHandle);
pub const Prefab = Named(engine.asset.PrefabHandle);
pub const Font = Named(engine.asset.FontHandle);

arena: std.heap.ArenaAllocator,
/// The registry's directory, which every entry's `source_path` is relative to (`sourcePath`).
directory: []const u8 = ".",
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

/// The game's registry as an index, or an empty one — with a warning, since the editor still edits
/// without names, showing uuids where they would be.
pub fn read(allocator: std.mem.Allocator, io: std.Io) RegistryIndex {
    const bytes = std.Io.Dir.cwd().readFileAlloc(io, options.registry_path, allocator, .limited(4 << 20)) catch |err| {
        log.warn("{s}: {t}; assets are shown by uuid", .{ options.registry_path, err });
        return .empty(allocator);
    };
    defer allocator.free(bytes);
    return RegistryIndex.parse(allocator, std.fs.path.dirname(options.registry_path) orelse ".", bytes) catch |err| {
        log.warn("{s}: {t}; assets are shown by uuid", .{ options.registry_path, err });
        return .empty(allocator);
    };
}

/// Nothing to pick from: the editor still runs, showing handles as uuids.
pub fn empty(allocator: std.mem.Allocator) RegistryIndex {
    return .{ .arena = .init(allocator) };
}

/// The registry `registry_bytes`, whose entries' sources are relative to `directory`.
pub fn parse(allocator: std.mem.Allocator, directory: []const u8, registry_bytes: []const u8) !RegistryIndex {
    var registry_index: RegistryIndex = .empty(allocator);
    errdefer registry_index.deinit();
    const arena = registry_index.arena.allocator();
    registry_index.directory = try arena.dupe(u8, directory);
    const registry = try asset.Registry.parse(arena, registry_bytes);
    var atlases: std.ArrayList(Atlas) = .empty;
    var tilemaps: std.ArrayList(Tilemap) = .empty;
    var scenes: std.ArrayList(Scene) = .empty;
    var prefabs: std.ArrayList(Prefab) = .empty;
    var fonts: std.ArrayList(Font) = .empty;
    for (registry.entries.items) |entry| {
        // Copied, both: a parsed string may point into `registry_bytes`, which the caller frees.
        const name = try arena.dupeSentinel(u8, entry.name, 0);
        const source_path = try arena.dupeSentinel(u8, entry.source_path, 0);
        switch (entry.handle()) {
            .atlas => |handle| try atlases.append(arena, .{ .name = name, .handle = handle, .source_path = source_path }),
            .tilemap => |handle| try tilemaps.append(arena, .{ .name = name, .handle = handle, .source_path = source_path }),
            .scene => |handle| try scenes.append(arena, .{ .name = name, .handle = handle, .source_path = source_path }),
            .prefab => |handle| try prefabs.append(arena, .{ .name = name, .handle = handle, .source_path = source_path }),
            .font => |handle| try fonts.append(arena, .{ .name = name, .handle = handle, .source_path = source_path }),
            else => {},
        }
    }
    std.mem.sort(Atlas, atlases.items, {}, byName(Atlas));
    std.mem.sort(Tilemap, tilemaps.items, {}, byName(Tilemap));
    std.mem.sort(Prefab, prefabs.items, {}, byName(Prefab));
    std.mem.sort(Font, fonts.items, {}, byName(Font));
    registry_index.atlases = atlases.items;
    registry_index.tilemaps = tilemaps.items;
    registry_index.scenes = scenes.items;
    registry_index.prefabs = prefabs.items;
    registry_index.fonts = fonts.items;
    return registry_index;
}

pub fn deinit(self: *RegistryIndex) void {
    self.arena.deinit();
}

/// The entry for `handle`, or `null` for one the registry does not have — a scene naming an asset
/// since removed.
pub fn find(comptime Entry: type, entries: []const Entry, handle: @FieldType(Entry, "handle")) ?Entry {
    for (entries) |entry| if (entry.handle.eql(handle)) return entry;
    return null;
}

/// Where an entry's source is, as a path from the working directory: its `source_path` read from the
/// registry's directory, as the registry means it. Caller owns the path.
pub fn sourcePath(self: *const RegistryIndex, allocator: std.mem.Allocator, source_path: []const u8) ![]u8 {
    return std.fs.path.join(allocator, &.{ self.directory, source_path });
}

/// The entry of `entries` whose source file is `path`, however either is spelled — or `null` when no
/// entry is that file.
pub fn findBySource(self: *const RegistryIndex, comptime Entry: type, allocator: std.mem.Allocator, entries: []const Entry, path: []const u8) !?Entry {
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
    const source = try registry_index.sourcePath(std.testing.allocator, found.source_path);
    defer std.testing.allocator.free(source);
    try std.testing.expectEqualStrings("/game/assets/scenes/level.json", source);
}

test "atlases, tilemaps, prefabs and fonts are listed by name, and nothing else" {
    const registry =
        \\[
        \\  { "name": "tiles", "uuid": "00000000-0000-4000-8000-0000000000a1", "source_path": "atlases/tiles.json", "metadata": { "atlas": { "color_space": "srgb" } } },
        \\  { "name": "hero", "uuid": "59872d1c-8aad-4abd-8757-748038857e51", "source_path": "textures/hero.png", "metadata": { "texture": { "color_space": "srgb" } } },
        \\  { "name": "props", "uuid": "00000000-0000-4000-8000-0000000000a2", "source_path": "atlases/props.json", "metadata": { "atlas": { "color_space": "srgb" } } },
        \\  { "name": "ground", "uuid": "00000000-0000-4000-8000-0000000000a3", "source_path": "tilemaps/ground.json", "metadata": { "tilemap": {} } },
        \\  { "name": "crate", "uuid": "00000000-0000-4000-8000-0000000000a4", "source_path": "prefabs/crate.json", "metadata": { "prefab": {} } },
        \\  { "name": "coin", "uuid": "00000000-0000-4000-8000-0000000000a5", "source_path": "prefabs/coin.json", "metadata": { "prefab": {} } },
        \\  { "name": "inter", "uuid": "00000000-0000-4000-8000-0000000000a6", "source_path": "fonts/Inter-Regular.ttf", "metadata": { "font": {} } }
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

    const tiles = try engine.asset.AtlasHandle.parse("00000000-0000-4000-8000-0000000000a1");
    try std.testing.expectEqualStrings("tiles", find(Atlas, registry_index.atlases, tiles).?.name);
    // The texture's uuid is in the registry, but not as an atlas.
    try std.testing.expect(find(Atlas, registry_index.atlases, try .parse("59872d1c-8aad-4abd-8757-748038857e51")) == null);
}

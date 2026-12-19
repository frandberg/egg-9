//! The files under the registry's directory that no entry names: what the Assets panel offers to
//! register, each with the kind its name and place suggest — or, for a JSON file of a format of ours
//! no directory says, its `"format"`. A file an entry reaches without naming it —
//! an atlas's page and its normal map, which its layout and metadata name, a model's buffers and images,
//! which the model names — is not a candidate, and
//! nor is one no kind fits (a font's license, a note): only an asset can be registered.
//!
//! **Found when asked, never each frame**: walking a project's asset tree is a disk read, so the
//! panel scans when it is opened, when it is told to, and after something is registered.

const std = @import("std");
const asset = @import("asset");
const RegistryIndex = @import("RegistryIndex.zig");

const log = std.log.scoped(.editor);

/// A file no entry names, and what it looks like it is.
pub const Candidate = struct {
    /// Relative to the registry's directory, as an entry would store it.
    source_path: [:0]const u8,
    kind: asset.Kind,
};

pub const Found = struct {
    arena: std.heap.ArenaAllocator,
    /// In path order.
    candidates: []const Candidate,

    pub fn deinit(self: *Found) void {
        self.arena.deinit();
    }
};

/// What `find` fails with: the registry's directory opened and walked, and out of memory.
pub const FindError = std.mem.Allocator.Error || std.Io.Dir.OpenError || std.Io.Dir.Iterator.Error;

/// Every file under the directory of the registry at `registry_path` that its entries do not name.
/// A registry that cannot be read names nothing, so every file is a candidate.
pub fn find(allocator: std.mem.Allocator, io: std.Io, registry_path: []const u8) FindError!Found {
    var found: Found = .{ .arena = .init(allocator), .candidates = &.{} };
    errdefer found.deinit();
    const arena = found.arena.allocator();
    const directory = RegistryIndex.anchor(registry_path);

    var named: std.StringHashMapUnmanaged(void) = .empty;
    try named.put(arena, std.fs.path.basename(registry_path), {});
    if (std.Io.Dir.cwd().readFileAlloc(io, registry_path, arena, .limited(asset.max_source_bytes))) |bytes| {
        if (asset.Registry.parse(arena, bytes)) |registry| {
            for (registry.entries.items) |entry| try nameWhatItReaches(arena, io, directory, entry, &named);
        } else |err| switch (err) {
            error.OutOfMemory => |e| return e,
            else => log.warn("{s}: {t}; every file is shown as unregistered", .{ registry_path, err }),
        }
    } else |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => log.warn("{s}: {t}; every file is shown as unregistered", .{ registry_path, err }),
    }

    var root = try std.Io.Dir.cwd().openDir(io, directory, .{ .iterate = true });
    defer root.close(io);
    var walker = try root.walk(allocator);
    defer walker.deinit();
    var candidates: std.ArrayList(Candidate) = .empty;
    while (try walker.next(io)) |entry| {
        if (entry.kind != .file or entry.basename[0] == '.') continue;
        // As the registry spells a source path: `/` between directories, on Windows too.
        const source_path = try arena.dupeSentinel(u8, entry.path, 0);
        if (std.fs.path.sep != '/') std.mem.replaceScalar(u8, source_path, std.fs.path.sep, '/');
        if (named.contains(source_path)) continue;
        const kind = try guessKindByFormat(arena, io, directory, source_path) orelse guessKind(source_path) orelse continue;
        try candidates.append(arena, .{ .source_path = source_path, .kind = kind });
    }
    std.mem.sort(Candidate, candidates.items, {}, struct {
        fn lessThan(_: void, a: Candidate, b: Candidate) bool {
            return std.mem.lessThan(u8, a.source_path, b.source_path);
        }
    }.lessThan);
    found.candidates = candidates.items;
    return found;
}

/// The files `entry` names, as source paths — `/` between directories: its source, for an atlas its
/// page and its normal map, which its layout and its metadata name relative to the layout, and for a
/// mesh or a collision mesh the buffers and images its model names beside it
/// (`asset.gltf.findExternalFiles`).
fn nameWhatItReaches(arena: std.mem.Allocator, io: std.Io, directory: []const u8, entry: asset.Registry.Entry, named: *std.StringHashMapUnmanaged(void)) !void {
    try named.put(arena, entry.source_path, {});
    switch (entry.metadata) {
        // Its collections file, which the scene reaches through its entry.
        .scene => |metadata| if (metadata.collections) |collections| try named.put(arena, collections, {}),
        .atlas => |metadata| {
            const beside = std.fs.path.dirnamePosix(entry.source_path) orelse "";
            if (metadata.normal_map) |normal_map| try named.put(arena, try joinSource(arena, beside, normal_map), {});
            const layout_path = try std.fs.path.join(arena, &.{ directory, entry.source_path });
            const bytes = std.Io.Dir.cwd().readFileAlloc(io, layout_path, arena, .limited(asset.max_source_bytes)) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                else => return,
            };
            const layout = asset.AtlasLayout.parse(arena, bytes) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                else => return,
            };
            try named.put(arena, try joinSource(arena, beside, layout.meta.image), {});
        },
        .mesh, .collision_mesh => {
            const beside = std.fs.path.dirnamePosix(entry.source_path) orelse "";
            const model_path = try std.fs.path.join(arena, &.{ directory, entry.source_path });
            const bytes = std.Io.Dir.cwd().readFileAlloc(io, model_path, arena, .limited(asset.gltf.max_model_bytes)) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                else => return,
            };
            const files = asset.gltf.findExternalFiles(arena, bytes) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                else => return,
            };
            for (files) |file| try named.put(arena, try joinSource(arena, beside, file), {});
        },
        else => {},
    }
}

/// `name` in the source directory `directory`, as the registry spells a source path.
fn joinSource(arena: std.mem.Allocator, directory: []const u8, name: []const u8) ![]const u8 {
    if (directory.len == 0) return name;
    return std.fmt.allocPrint(arena, "{s}/{s}", .{ directory, name });
}

/// The kind a JSON file says it is by its `"format"`, for the formats of ours no directory is kept to —
/// a rig and a rig clip, which sit together wherever their art is — or `null`: another format, or a
/// file that cannot be read or is no JSON object, which `guessKind` judges by its place instead.
fn guessKindByFormat(arena: std.mem.Allocator, io: std.Io, directory: []const u8, source_path: []const u8) std.mem.Allocator.Error!?asset.Kind {
    if (!std.ascii.eqlIgnoreCase(std.fs.path.extension(source_path), ".json")) return null;
    const path = try std.fs.path.join(arena, &.{ directory, source_path });
    const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(asset.max_source_bytes)) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => return null,
    };
    const Envelope = struct { format: []const u8 = "" };
    const envelope = std.json.parseFromSliceLeaky(Envelope, arena, bytes, .{ .ignore_unknown_fields = true }) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => return null,
    };
    if (std.mem.eql(u8, envelope.format, asset.Rig.format_name)) return .rig;
    if (std.mem.eql(u8, envelope.format, asset.RigClip.format_name)) return .rig_clip;
    return null;
}

/// What a file looks like it is, by its extension and, for JSON, the directory each kind keeps to.
/// `source_path` is spelled as the registry spells one, `/` between directories.
pub fn guessKind(source_path: []const u8) ?asset.Kind {
    const extension = std.fs.path.extension(source_path);
    const first = if (std.mem.indexOfScalar(u8, source_path, '/')) |end| source_path[0..end] else "";
    const is = struct {
        fn any(text: []const u8, options: []const []const u8) bool {
            for (options) |option| if (std.ascii.eqlIgnoreCase(text, option)) return true;
            return false;
        }
    }.any;
    if (is(extension, &.{ ".png", ".jpg", ".jpeg" })) return .texture;
    if (is(extension, &.{ ".vert", ".frag", ".comp" })) return .shader;
    if (is(extension, &.{ ".ttf", ".otf" })) return .font;
    if (is(extension, &.{ ".gltf", ".glb" })) return .mesh;
    if (is(extension, &.{ ".wav", ".ogg" })) return .sound;
    if (!is(extension, &.{".json"})) return null;
    // A scene's collections file is the scene's, never an asset of its own; nor is what the editor
    // keeps beside a scene or a prefab.
    if (std.ascii.endsWithIgnoreCase(source_path, ".collections.json")) return null;
    if (std.ascii.endsWithIgnoreCase(source_path, ".editor.json")) return null;
    if (std.mem.eql(u8, first, "scenes")) return .scene;
    if (std.mem.eql(u8, first, "prefabs")) return .prefab;
    if (std.mem.eql(u8, first, "tilemaps")) return .tilemap;
    if (std.mem.eql(u8, first, "atlases")) return .atlas;
    if (std.mem.eql(u8, first, "animators")) return .animator;
    return null;
}

test "a file's kind is guessed from its extension and, for JSON, its directory" {
    try std.testing.expectEqual(@as(?asset.Kind, .texture), guessKind("textures/hero.PNG"));
    try std.testing.expectEqual(@as(?asset.Kind, .shader), guessKind("shaders/post.frag"));
    try std.testing.expectEqual(@as(?asset.Kind, .font), guessKind("fonts/Inter.ttf"));
    try std.testing.expectEqual(@as(?asset.Kind, .mesh), guessKind("models/crate.GLB"));
    try std.testing.expectEqual(@as(?asset.Kind, .mesh), guessKind("models/crate.gltf"));
    try std.testing.expectEqual(@as(?asset.Kind, .sound), guessKind("sounds/jump.WAV"));
    try std.testing.expectEqual(@as(?asset.Kind, .sound), guessKind("music/theme.ogg"));
    try std.testing.expectEqual(@as(?asset.Kind, .scene), guessKind("scenes/level_2.json"));
    try std.testing.expectEqual(@as(?asset.Kind, null), guessKind("scenes/level_2.collections.json"));
    try std.testing.expectEqual(@as(?asset.Kind, null), guessKind("scenes/level_2.editor.json"));
    try std.testing.expectEqual(@as(?asset.Kind, null), guessKind("prefabs/crate.editor.json"));
    try std.testing.expectEqual(@as(?asset.Kind, .prefab), guessKind("prefabs/coin.json"));
    try std.testing.expectEqual(@as(?asset.Kind, .tilemap), guessKind("tilemaps/ground.json"));
    try std.testing.expectEqual(@as(?asset.Kind, .atlas), guessKind("atlases/hero.json"));
    try std.testing.expectEqual(@as(?asset.Kind, null), guessKind("notes/todo.json"));
    try std.testing.expectEqual(@as(?asset.Kind, null), guessKind("README.md"));
}

test "a file an entry names, or reaches, is not a candidate" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = std.testing.io;
    try tmp.dir.createDirPath(io, "atlases");
    try tmp.dir.createDirPath(io, "scenes");
    try tmp.dir.writeFile(io, .{ .sub_path = "registry.json", .data =
        \\[
        \\  { "name": "hero", "uuid": "00000000-0000-4000-8000-0000000000a1", "source_path": "atlases/hero.json", "metadata": { "atlas": { "normal_map": "hero_n.png" } } }
        \\]
    });
    try tmp.dir.writeFile(io, .{ .sub_path = "atlases/hero.json", .data =
        \\{ "frames": [], "meta": { "image": "hero.png", "size": { "w": 1, "h": 1 } } }
    });
    for ([_][]const u8{ "atlases/hero.png", "atlases/hero_n.png", "scenes/level.json", ".DS_Store", "atlases/LICENSE.txt" }) |name| {
        try tmp.dir.writeFile(io, .{ .sub_path = name, .data = "x" });
    }
    const registry_path = try std.fs.path.join(std.testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path, "registry.json" });
    defer std.testing.allocator.free(registry_path);
    var found = try find(std.testing.allocator, io, registry_path);
    defer found.deinit();
    try std.testing.expectEqual(@as(usize, 1), found.candidates.len);
    try std.testing.expectEqualStrings("scenes/level.json", found.candidates[0].source_path);
    try std.testing.expectEqual(asset.Kind.scene, found.candidates[0].kind);
}

test "the buffers and images a registered model names are not candidates" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = std.testing.io;
    try tmp.dir.createDirPath(io, "models");
    try tmp.dir.writeFile(io, .{ .sub_path = "registry.json", .data =
        \\[
        \\  { "name": "crate", "uuid": "00000000-0000-4000-8000-0000000000a1", "source_path": "models/crate.gltf", "metadata": { "mesh": {} } }
        \\]
    });
    try tmp.dir.writeFile(io, .{ .sub_path = "models/crate.gltf", .data =
        \\{ "asset": { "version": "2.0" }, "buffers": [{ "uri": "crate.bin", "byteLength": 4 }], "images": [{ "uri": "crate%20color.png" }] }
    });
    // The model's image, and a texture of its own beside it.
    for ([_][]const u8{ "models/crate.bin", "models/crate color.png", "models/barrel.png" }) |name| {
        try tmp.dir.writeFile(io, .{ .sub_path = name, .data = "x" });
    }
    const registry_path = try std.fs.path.join(std.testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path, "registry.json" });
    defer std.testing.allocator.free(registry_path);
    var found = try find(std.testing.allocator, io, registry_path);
    defer found.deinit();
    try std.testing.expectEqual(@as(usize, 1), found.candidates.len);
    try std.testing.expectEqualStrings("models/barrel.png", found.candidates[0].source_path);
}

test "a JSON file whose format is a rig's or a rig clip's is suggested as one, wherever it sits" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = std.testing.io;
    try tmp.dir.createDirPath(io, "characters");
    try tmp.dir.writeFile(io, .{ .sub_path = "registry.json", .data = "[]" });
    try tmp.dir.writeFile(io, .{ .sub_path = "characters/hero.json", .data = "{\"format\": \"egg9.rig\", \"version\": 1, \"bones\": []}" });
    try tmp.dir.writeFile(io, .{ .sub_path = "characters/hero_run.json", .data = "{\"format\": \"egg9.rig_clip\", \"version\": 1}" });
    // Another format, and no JSON object at all, are left to their place, which says nothing here.
    try tmp.dir.writeFile(io, .{ .sub_path = "characters/notes.json", .data = "{\"format\": \"something\"}" });
    try tmp.dir.writeFile(io, .{ .sub_path = "characters/list.json", .data = "[1, 2]" });
    const registry_path = try std.fs.path.join(std.testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path, "registry.json" });
    defer std.testing.allocator.free(registry_path);
    var found = try find(std.testing.allocator, io, registry_path);
    defer found.deinit();
    try std.testing.expectEqual(@as(usize, 2), found.candidates.len);
    try std.testing.expectEqualStrings("characters/hero.json", found.candidates[0].source_path);
    try std.testing.expectEqual(asset.Kind.rig, found.candidates[0].kind);
    try std.testing.expectEqualStrings("characters/hero_run.json", found.candidates[1].source_path);
    try std.testing.expectEqual(asset.Kind.rig_clip, found.candidates[1].kind);
}

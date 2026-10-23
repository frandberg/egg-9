//! `names`: the generated `asset_names.zig` — every registry asset as a kind-typed handle, every
//! atlas's sprites as indices, every scene's named entities as uuids and every prefab's as
//! `asset.PrefabEntity` — which an app `@import`s so a renamed or removed asset, sprite or entity
//! breaks its build.
//!
//! Its own file, apart from `main.zig`, which is the command line: this is a generator.

const std = @import("std");
const asset = @import("asset");
const ops = @import("registry_ops");

const Context = ops.Context;
const fail = @import("command_line.zig").fail;

/// A generated Zig file naming every asset in the registry, for the app to `@import`:
///
///     pub const test_texture: asset.TextureHandle = .fromInt(0x59872d1c…);
///
/// Referencing an asset by name means renaming or deleting it breaks the build, rather than
/// failing with `AssetNotFound` at run time. Handles are kind-typed rather than the `Handle` union,
/// so they pass straight into `Assets.texture`/`shaderCode` and using a shader name where a texture
/// is wanted is a compile error.
///
/// Names are free-form in the registry, an atlas's layout and a scene, so one that cannot be a bare
/// declaration name — a space, a keyword, a primitive such as `type`, `u8` or `null`, or `_` — is
/// written quoted (`std.zig.fmtId`): `@"my asset"` is referenced as `names.@"my asset"`.
pub fn renderNames(ctx: Context, writer: *std.Io.Writer, registry: asset.Registry, sources: Sources) !void {
    try writer.writeAll(
        \\//! Generated from registry.json — do not edit.
        \\
        \\const asset = @import("asset");
        \\
        \\
    );

    for (registry.entries.items) |entry| {
        const type_name = switch (entry.kind()) {
            .texture => "TextureHandle",
            .shader => "ShaderHandle",
            .atlas => "AtlasHandle",
            .scene => "SceneHandle",
            .tilemap => "TilemapHandle",
            .prefab => "PrefabHandle",
            .font => "FontHandle",
        };
        try writer.writeAll("pub const ");
        try writer.print("{f}", .{std.zig.fmtId(entry.name)});
        // `fromInt` asserts the v4 bits, and these are comptime-evaluated container-level consts,
        // so a malformed uuid in the registry becomes a compile error rather than a bad handle.
        try writer.print(": asset.{s} = .fromInt(0x{x:0>32});\n", .{ type_name, entry.uuid.value });

        switch (entry.kind()) {
            .atlas => {
                const layout_path = sources.atlases.find(entry.name) orelse
                    return fail("no --layout given for atlas '{s}'", .{entry.name});
                try renderAtlasSprites(ctx, writer, entry.name, layout_path);
            },
            inline .scene, .prefab => |kind| {
                const what = @tagName(kind);
                const pairs = if (kind == .scene) sources.scenes else sources.prefabs;
                const path = pairs.find(entry.name) orelse
                    return fail("no --" ++ what ++ "-source given for " ++ what ++ " '{s}'", .{entry.name});
                const bytes = try ops.readFile(ctx, path);
                const read = if (kind == .scene) asset.scene.readEntityTags(ctx.allocator, bytes) else asset.scene.readPrefabEntityNames(ctx.allocator, bytes);
                const tagged = read catch |err| {
                    return fail("unable to read the entities of " ++ what ++ " '{s}' ({s}): {t}", .{ entry.name, path, err });
                };
                const conflicts = renderEntityNames(ctx.allocator, writer, entry.name, tagged, if (kind == .scene) .scene else .{ .prefab = entry.uuid.as(asset.PrefabHandle) }) catch |err| {
                    return fail(what ++ " '{s}' ({s}): {t}", .{ entry.name, path, err });
                };
                if (conflicts.len != 0) {
                    var message: std.Io.Writer.Allocating = .init(ctx.allocator);
                    for (conflicts) |conflict| {
                        try message.writer.print("\n  '{s}' is the tag of", .{conflict.tag});
                        for (conflict.entities) |index| try message.writer.print(" {s}", .{tagged[index].uuid});
                    }
                    return fail(what ++ " '{s}' ({s}): a tag is one entity's, and these are shared:{s}", .{ entry.name, path, message.written() });
                }
            },
            else => {},
        }
    }
}

/// The files the build hands over, each paired with its asset's name: every atlas's layout, every
/// scene's and every prefab's source.
pub const Sources = struct {
    atlases: Pairs = .{},
    scenes: Pairs = .{},
    prefabs: Pairs = .{},

    /// Asset names and their files, by index: `--atlas`/`--layout`, `--scene`/`--scene-source`,
    /// `--prefab`/`--prefab-source`.
    pub const Pairs = struct {
        names: []const []const u8 = &.{},
        paths: []const []const u8 = &.{},

        /// The file given for the asset `name`.
        pub fn find(self: Pairs, name: []const u8) ?[]const u8 {
            for (self.names, self.paths) |asset_name, path| {
                if (std.mem.eql(u8, asset_name, name)) return path;
            }
            return null;
        }
    };
};

/// A namespace per scene or prefab, one constant per named entity, so an app finds its player the way
/// it finds an asset and retagging the entity breaks the build rather than losing it at run time:
///
///     pub const level_entities = struct { pub const player: asset.EntityUuid = .fromInt(0x…); };
///
/// A prefab's are `asset.PrefabEntity`s — the prefab and the entity's uuid in it — which no scene
/// holds, and which an app finds an instance's entity by (`engine.scene.findInstanceEntity`):
///
///     pub const coin_entities = struct { pub const glow: asset.PrefabEntity = .{ .prefab = .fromInt(0x…), .uuid = .fromInt(0x…) }; };
///
/// Returns the tag conflicts instead, writing nothing, when a tag is used twice
/// (`asset.scene.findTagConflicts`) — the caller names the entities. Empty when it wrote the namespace. What it returns is in `allocator`, freed with the arena the tool runs in.
fn renderEntityNames(
    allocator: std.mem.Allocator,
    writer: *std.Io.Writer,
    name: []const u8,
    tagged: []const asset.scene.Tagged,
    of: union(enum) { scene, prefab: asset.PrefabHandle },
) ![]const asset.scene.TagConflict {
    const tags = try allocator.alloc([]const u8, tagged.len);
    for (tagged, tags) |entity, *tag| tag.* = entity.tag;
    const conflicts = try asset.scene.findTagConflicts(allocator, tags);
    if (conflicts.len != 0) return conflicts;

    switch (of) {
        .scene => try writer.print("/// The tagged entities of the scene `{s}`, each its uuid.\n", .{name}),
        .prefab => try writer.print("/// The named entities of the prefab `{s}`: what an instance's entity is found by.\n", .{name}),
    }
    try writer.writeAll("pub const ");
    const namespace = try std.fmt.allocPrint(allocator, "{s}_entities", .{name});
    defer allocator.free(namespace);
    try writer.print("{f}", .{std.zig.fmtId(namespace)});
    try writer.writeAll(" = struct {\n");
    for (tagged) |entity| {
        const uuid = try asset.EntityUuid.parse(entity.uuid);
        try writer.writeAll("    pub const ");
        try writer.print("{f}", .{std.zig.fmtId(entity.tag)});
        switch (of) {
            .scene => try writer.print(": asset.EntityUuid = .fromInt(0x{x:0>32});\n", .{uuid.value}),
            .prefab => |prefab| try writer.print(": asset.PrefabEntity = .{{ .prefab = .fromInt(0x{x:0>32}), .uuid = .fromInt(0x{x:0>32}) }};\n", .{ prefab.value, uuid.value }),
        }
    }
    try writer.writeAll("};\n");
    return &.{};
}

/// A namespace of sprite indices per atlas, so an app names a sprite the way it names an asset and
/// renaming one in the layout breaks the build rather than silently drawing the wrong thing.
///
/// Indices rather than names: the value goes straight into `Atlas.sprite`, so the per-quad cost is
/// an array index instead of a string compare.
fn renderAtlasSprites(
    ctx: Context,
    writer: *std.Io.Writer,
    name: []const u8,
    layout_path: []const u8,
) !void {
    const bytes = try ops.readFile(ctx, layout_path);
    const layout = asset.AtlasLayout.parse(ctx.allocator, bytes) catch |err| {
        return fail("unable to parse atlas layout '{s}': {t}", .{ layout_path, err });
    };

    try writer.print("/// Sprite indices for `{s}`, in the order its layout lists them.\n", .{name});
    try writer.writeAll("pub const ");
    const namespace = try std.fmt.allocPrint(ctx.allocator, "{s}_sprites", .{name});
    try writer.print("{f}", .{std.zig.fmtId(namespace)});
    try writer.writeAll(" = struct {\n");
    for (layout.frames, 0..) |frame, index| {
        try writer.writeAll("    pub const ");
        // Exporters commonly write a filename with an extension here ("player 0.png"), which is not
        // a bare identifier — `fmtId` quotes it rather than mangling it.
        try writer.print("{f}", .{std.zig.fmtId(frame.filename)});
        try writer.print(": u32 = {d};\n", .{index});
    }
    try writer.writeAll("};\n");
    try renderAtlasAnimations(ctx.allocator, writer, name, layout);
}

/// A namespace of animation indices per atlas — one per frame tag, as `<atlas>_sprites` has one per
/// frame — so code plays an animation by a name the build checks, and renaming the tag breaks the
/// build. Indices, for `Atlas.animation`, as sprites' are for `Atlas.sprite`. Written for every atlas,
/// empty for one with no tags, so naming the namespace never depends on the art.
fn renderAtlasAnimations(
    allocator: std.mem.Allocator,
    writer: *std.Io.Writer,
    name: []const u8,
    layout: asset.AtlasLayout,
) !void {
    try writer.print("/// Animation indices for `{s}`: its frame tags, in the order its layout lists them.\n", .{name});
    try writer.writeAll("pub const ");
    const namespace = try std.fmt.allocPrint(allocator, "{s}_animations", .{name});
    defer allocator.free(namespace);
    try writer.print("{f}", .{std.zig.fmtId(namespace)});
    try writer.writeAll(" = struct {\n");
    for (layout.meta.frameTags, 0..) |tag, index| {
        try writer.writeAll("    pub const ");
        try writer.print("{f}", .{std.zig.fmtId(tag.name)});
        try writer.print(": u32 = {d};\n", .{index});
    }
    try writer.writeAll("};\n");
}

test "a scene's tagged entities become uuid constants, quoted where they are not identifiers" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    const conflicts = try renderEntityNames(arena.allocator(), &out.writer, "level", &.{
        .{ .tag = "player", .uuid = "11111111-1111-4111-8111-111111111111" },
        .{ .tag = "coin 1", .uuid = "22222222-2222-4222-8222-222222222222" },
    }, .scene);
    try std.testing.expectEqual(@as(usize, 0), conflicts.len);
    try std.testing.expectEqualStrings(
        \\/// The tagged entities of the scene `level`, each its uuid.
        \\pub const level_entities = struct {
        \\    pub const player: asset.EntityUuid = .fromInt(0x11111111111141118111111111111111);
        \\    pub const @"coin 1": asset.EntityUuid = .fromInt(0x22222222222242228222222222222222);
        \\};
        \\
    , out.written());
}

test "a name that is a primitive or `_` is quoted, as a bare one would not compile as a declaration" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    _ = try renderEntityNames(arena.allocator(), &out.writer, "level", &.{
        .{ .tag = "type", .uuid = "11111111-1111-4111-8111-111111111111" },
        .{ .tag = "u8", .uuid = "22222222-2222-4222-8222-222222222222" },
        .{ .tag = "null", .uuid = "33333333-3333-4333-8333-333333333333" },
        .{ .tag = "true", .uuid = "44444444-4444-4444-8444-444444444444" },
        .{ .tag = "_", .uuid = "55555555-5555-4555-8555-555555555555" },
    }, .scene);
    try std.testing.expectEqualStrings(
        \\/// The tagged entities of the scene `level`, each its uuid.
        \\pub const level_entities = struct {
        \\    pub const @"type": asset.EntityUuid = .fromInt(0x11111111111141118111111111111111);
        \\    pub const @"u8": asset.EntityUuid = .fromInt(0x22222222222242228222222222222222);
        \\    pub const @"null": asset.EntityUuid = .fromInt(0x33333333333343338333333333333333);
        \\    pub const @"true": asset.EntityUuid = .fromInt(0x44444444444444448444444444444444);
        \\    pub const @"_": asset.EntityUuid = .fromInt(0x55555555555545558555555555555555);
        \\};
        \\
    , out.written());
}

test "a prefab's named entities become prefab entities, carrying the prefab, said to be what an instance's entity is found by" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    const conflicts = try renderEntityNames(arena.allocator(), &out.writer, "coin", &.{
        .{ .tag = "glow", .uuid = "11111111-1111-4111-8111-111111111111" },
    }, .{ .prefab = .fromInt(0x99999999999949998999999999999999) });
    try std.testing.expectEqual(@as(usize, 0), conflicts.len);
    try std.testing.expectEqualStrings(
        \\/// The named entities of the prefab `coin`: what an instance's entity is found by.
        \\pub const coin_entities = struct {
        \\    pub const glow: asset.PrefabEntity = .{ .prefab = .fromInt(0x99999999999949998999999999999999), .uuid = .fromInt(0x11111111111141118111111111111111) };
        \\};
        \\
    , out.written());
}

test "a scene tagging two entities alike writes nothing and says which" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    const conflicts = try renderEntityNames(arena.allocator(), &out.writer, "level", &.{
        .{ .tag = "coin", .uuid = "11111111-1111-4111-8111-111111111111" },
        .{ .tag = "saw", .uuid = "22222222-2222-4222-8222-222222222222" },
        .{ .tag = "coin", .uuid = "33333333-3333-4333-8333-333333333333" },
    }, .scene);
    try std.testing.expectEqual(@as(usize, 1), conflicts.len);
    try std.testing.expectEqualStrings("coin", conflicts[0].tag);
    try std.testing.expectEqualSlices(usize, &.{ 0, 2 }, conflicts[0].entities);
    try std.testing.expectEqualStrings("", out.written());
}

test "an atlas's frame tags become animation indices, and an atlas without tags an empty namespace" {
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    const layout: asset.AtlasLayout = .{
        .frames = &.{},
        .meta = .{ .image = "p.png", .size = .{ .w = 1, .h = 1 }, .frameTags = &.{
            .{ .name = "run", .from = 0, .to = 1 },
            .{ .name = "jump up", .from = 2, .to = 2 },
        } },
    };
    try renderAtlasAnimations(std.testing.allocator, &out.writer, "hero", layout);
    try std.testing.expectEqualStrings(
        \\/// Animation indices for `hero`: its frame tags, in the order its layout lists them.
        \\pub const hero_animations = struct {
        \\    pub const run: u32 = 0;
        \\    pub const @"jump up": u32 = 1;
        \\};
        \\
    , out.written());

    var bare: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer bare.deinit();
    try renderAtlasAnimations(std.testing.allocator, &bare.writer, "tiles", .{ .frames = &.{}, .meta = .{ .image = "p.png", .size = .{ .w = 1, .h = 1 } } });
    try std.testing.expect(std.mem.indexOf(u8, bare.written(), "pub const tiles_animations = struct {\n};") != null);
}

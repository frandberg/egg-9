//! `names`: the generated `asset_names.zig` — every registry asset as a kind-typed handle, every
//! atlas's sprites as indices, and every scene's named entities as uuids — which an app `@import`s so
//! a renamed or removed asset, sprite or entity breaks its build.
//!
//! **Its own file, apart from `main.zig`** (root `CLAUDE.md`, Structure): `main.zig` is argument
//! parsing, and this is a generator. It sat at the bottom of `main.zig`, which this tool's own docs and
//! `ops.zig`'s header already said held nothing but the command line.

const std = @import("std");
const asset = @import("asset");
const ops = @import("asset_ops");

const Context = ops.Context;
const fail = ops.fail;

/// A generated Zig file naming every asset in the registry, for the app to `@import`:
///
///     pub const test_texture: asset.TextureHandle = .fromInt(0x59872d1c…);
///
/// Referencing an asset by name means renaming or deleting it breaks the build, rather than
/// failing with `AssetNotFound` at run time. Handles are kind-typed rather than the `Handle` union,
/// so they pass straight into `Assets.texture`/`shaderCode` and using a shader name where a texture
/// is wanted is a compile error.
pub fn renderNames(
    ctx: Context,
    writer: *std.Io.Writer,
    registry: asset.Registry,
    atlas_names: []const []const u8,
    layout_paths: []const []const u8,
    scene_names: []const []const u8,
    scene_paths: []const []const u8,
) !void {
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
        };
        try writer.writeAll("pub const ");
        try writeIdentifier(writer, entry.name);
        // `fromInt` asserts the v4 bits, and these are comptime-evaluated container-level consts,
        // so a malformed uuid in the registry becomes a compile error rather than a bad handle.
        try writer.print(": asset.{s} = .fromInt(0x{x:0>32});\n", .{ type_name, entry.uuid.value });

        switch (entry.kind()) {
            .atlas => {
                const layout_path = pathFor(atlas_names, layout_paths, entry.name) orelse
                    return fail("no --layout given for atlas '{s}'", .{entry.name});
                try renderAtlasSprites(ctx, writer, entry.name, layout_path);
            },
            .scene => {
                const scene_path = pathFor(scene_names, scene_paths, entry.name) orelse
                    return fail("no --scene-source given for scene '{s}'", .{entry.name});
                const named = asset.scene.entityNames(ctx.allocator, try ops.readFile(ctx, scene_path)) catch |err| {
                    return fail("unable to read the entities of scene '{s}' ({s}): {t}", .{ entry.name, scene_path, err });
                };
                const problem = renderSceneEntities(ctx.allocator, writer, entry.name, named) catch |err| {
                    return fail("scene '{s}' ({s}): {t}", .{ entry.name, scene_path, err });
                };
                if (problem) |found| switch (found) {
                    .empty => |index| return fail("scene '{s}' ({s}): entity {s} has an empty name — an entity is named or has no name at all", .{ entry.name, scene_path, named[index].uuid }),
                    .duplicate => |pair| return fail("scene '{s}' ({s}): entities {s} and {s} are both named '{s}' — a name is one entity's", .{ entry.name, scene_path, named[pair.first].uuid, named[pair.second].uuid, named[pair.first].name }),
                };
            },
            else => {},
        }
    }
}

/// The path given for the asset `name`, from the build's `--atlas`/`--layout` or
/// `--scene`/`--scene-source` pairs.
fn pathFor(
    asset_names: []const []const u8,
    paths: []const []const u8,
    name: []const u8,
) ?[]const u8 {
    for (asset_names, paths) |asset_name, path| {
        if (std.mem.eql(u8, asset_name, name)) return path;
    }
    return null;
}

/// A namespace of entity uuids per scene, one per named entity, so a game finds its player the way it
/// finds an asset and renaming the entity breaks the build rather than losing it at run time:
///
///     pub const level_entities = struct { pub const player: asset.EntityUuid = .fromInt(0x…); };
///
/// Returns what is wrong with the scene's names instead, writing nothing, when a name is empty or used
/// twice (`asset.scene.nameProblem`) — the caller names the entities.
fn renderSceneEntities(
    allocator: std.mem.Allocator,
    writer: *std.Io.Writer,
    name: []const u8,
    named: []const asset.scene.Named,
) !?asset.scene.NameProblem {
    const entity_names = try allocator.alloc([]const u8, named.len);
    defer allocator.free(entity_names);
    for (named, entity_names) |entity, *entity_name| entity_name.* = entity.name;
    if (asset.scene.nameProblem(entity_names)) |problem| return problem;

    try writer.print("/// The named entities of the scene `{s}`, each its uuid.\n", .{name});
    try writer.writeAll("pub const ");
    const namespace = try std.fmt.allocPrint(allocator, "{s}_entities", .{name});
    defer allocator.free(namespace);
    try writeIdentifier(writer, namespace);
    try writer.writeAll(" = struct {\n");
    for (named) |entity| {
        const uuid = try asset.EntityUuid.parse(entity.uuid);
        try writer.writeAll("    pub const ");
        try writeIdentifier(writer, entity.name);
        try writer.print(": asset.EntityUuid = .fromInt(0x{x:0>32});\n", .{uuid.value});
    }
    try writer.writeAll("};\n");
    return null;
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
    const layout = asset.atlas.parse(ctx.allocator, bytes) catch |err| {
        return fail("unable to parse atlas layout '{s}': {t}", .{ layout_path, err });
    };

    try writer.print("/// Sprite indices for `{s}`, in the order its layout lists them.\n", .{name});
    try writer.writeAll("pub const ");
    const namespace = try std.fmt.allocPrint(ctx.allocator, "{s}_sprites", .{name});
    try writeIdentifier(writer, namespace);
    try writer.writeAll(" = struct {\n");
    for (layout.frames, 0..) |frame, index| {
        try writer.writeAll("    pub const ");
        // Exporters commonly write a filename with an extension here ("player 0.png"), which is not
        // a bare identifier — `writeIdentifier` quotes it rather than mangling it.
        try writeIdentifier(writer, frame.filename);
        try writer.print(": u32 = {d};\n", .{index});
    }
    try writer.writeAll("};\n");
}

/// Asset names are free-form in the registry, so anything that isn't already a legal bare
/// identifier is emitted as a quoted one. `@"my asset"` is still referenced as `names.@"my asset"`.
fn writeIdentifier(writer: *std.Io.Writer, name: []const u8) !void {
    if (std.zig.isValidId(name)) {
        try writer.writeAll(name);
        return;
    }
    try writer.writeAll("@\"");
    try std.zig.stringEscape(name, writer);
    try writer.writeAll("\"");
}

test "a scene's named entities become uuid constants, quoted where they are not identifiers" {
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    const problem = try renderSceneEntities(std.testing.allocator, &out.writer, "level", &.{
        .{ .name = "player", .uuid = "11111111-1111-4111-8111-111111111111" },
        .{ .name = "coin 1", .uuid = "22222222-2222-4222-8222-222222222222" },
    });
    try std.testing.expectEqual(@as(?asset.scene.NameProblem, null), problem);
    try std.testing.expectEqualStrings(
        \\/// The named entities of the scene `level`, each its uuid.
        \\pub const level_entities = struct {
        \\    pub const player: asset.EntityUuid = .fromInt(0x11111111111141118111111111111111);
        \\    pub const @"coin 1": asset.EntityUuid = .fromInt(0x22222222222242228222222222222222);
        \\};
        \\
    , out.written());
}

test "a scene naming two entities alike writes nothing and says which two" {
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    const problem = try renderSceneEntities(std.testing.allocator, &out.writer, "level", &.{
        .{ .name = "coin", .uuid = "11111111-1111-4111-8111-111111111111" },
        .{ .name = "saw", .uuid = "22222222-2222-4222-8222-222222222222" },
        .{ .name = "coin", .uuid = "33333333-3333-4333-8333-333333333333" },
    }) orelse return error.TestExpectedProblem;
    try std.testing.expectEqual(@as(usize, 0), problem.duplicate.first);
    try std.testing.expectEqual(@as(usize, 2), problem.duplicate.second);
    try std.testing.expectEqualStrings("", out.written());
}

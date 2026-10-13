//! `names`: the generated `asset_names.zig` — every registry asset as a kind-typed handle, and every
//! atlas's sprites as indices — which an app `@import`s so a renamed or removed asset breaks its build.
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
        };
        try writer.writeAll("pub const ");
        try writeIdentifier(writer, entry.name);
        // `fromInt` asserts the v4 bits, and these are comptime-evaluated container-level consts,
        // so a malformed uuid in the registry becomes a compile error rather than a bad handle.
        try writer.print(": asset.{s} = .fromInt(0x{x:0>32});\n", .{ type_name, entry.uuid.value });

        if (entry.kind() != .atlas) continue;
        const layout_path = layoutFor(atlas_names, layout_paths, entry.name) orelse
            return fail("no --layout given for atlas '{s}'", .{entry.name});
        try renderAtlasSprites(ctx, writer, entry.name, layout_path);
    }
}

fn layoutFor(
    atlas_names: []const []const u8,
    layout_paths: []const []const u8,
    name: []const u8,
) ?[]const u8 {
    for (atlas_names, layout_paths) |atlas_name, path| {
        if (std.mem.eql(u8, atlas_name, name)) return path;
    }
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

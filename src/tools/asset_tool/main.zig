//! The asset pipeline's build-time executable: everything that touches `registry.json`, plus the
//! two generators that need an asset's *uuid*.
//!
//! It exists because `asset` imports `utils` for the uuid generic, and build.zig's own compilation
//! can resolve nothing but `std` — so the build cannot `@import` `Registry` or `Manifest` by
//! relative path the way it does `src/assets/format/`. The alternative was manipulating both files
//! at the `std.json.Value` level inside build scripts, which would put the schema in string
//! literals, add a second writer of the manifest format, and need a hand-rolled
//! `std.Build.Cache.Manifest` to recover the caching `Run` gives away. A host binary keeps one
//! definition of every format and one place the logic is unit-tested — and it is the same interface
//! a future editor drives, which is why the registry is edited here rather than declared in Zig.
//!
//! `add`, `set`, `remove` and `list` are meant to be typed, through `zig build asset-reg -- …`.
//! `manifest` and `names` are not: each is driven by a cached `Run` in `build/assets/assets.zig`.

const std = @import("std");
const clap = @import("clap");
const asset = @import("asset");

const args_mod = @import("args.zig");
const ops = @import("asset_ops");

const Context = ops.Context;
const fail = ops.fail;
const print = ops.print;

const Command = enum { add, set, remove, list, manifest, names };

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();

    var iter = try init.minimal.args.iterateAllocator(allocator);
    _ = iter.next(); // exe

    // The subcommand is the only positional. Everything after it is parsed again, against that
    // subcommand's own parameters, so flag order is free and the build can append `--registry=`
    // after whatever the user typed.
    const command_text = iter.next() orelse return fail("missing command\n{s}", .{usage});
    const command = std.meta.stringToEnum(Command, command_text) orelse
        return fail("unknown command '{s}'\n{s}", .{ command_text, usage });

    switch (command) {
        inline else => |cmd| return run(cmd, init, allocator, &iter),
    }
}

fn run(
    comptime command: Command,
    init: std.process.Init,
    allocator: std.mem.Allocator,
    iter: *std.process.Args.Iterator,
) !void {
    const params = comptime clap.parseParamsComptime(usageFor(command));

    var diag: clap.Diagnostic = .{};
    var res = clap.parseEx(clap.Help, &params, .{ .str = clap.parsers.string }, iter, .{
        .allocator = allocator,
        .diagnostic = &diag,
    }) catch |err| {
        var buffer: [512]u8 = undefined;
        var stderr = std.Io.File.stderr().writer(init.io, &buffer);
        diag.report(&stderr.interface, err) catch {};
        stderr.interface.flush() catch {};
        return fail("see `{s} --help`", .{@tagName(command)});
    };
    defer res.deinit();

    if (res.args.help != 0) return printHelp(init.io, command, &params);

    const ctx: Context = .{
        .allocator = allocator,
        .io = init.io,
        // Optional: without it the nearest `registry.json` at or above the working directory wins,
        // which is what lets the installed binary be run directly from inside the asset tree.
        .registry_path = try ops.resolveRegistryPath(init.io, allocator, res.args.registry),
    };

    return switch (command) {
        .add => addAsset(ctx, res.args),
        .set => setAsset(ctx, res.args),
        .remove => removeAsset(ctx, res.args),
        .list => listAssets(ctx),
        .manifest => writeManifest(ctx, res.args),
        .names => writeNames(ctx, res.args),
    };
}

/// Each subcommand's clap usage: the shared parameters plus its own. `add`'s are generated from
/// `Kind` and from every kind's `MetaData` fields, so a new kind or a new metadata field gets its
/// flag with no edit here — see `args.zig`.
///
/// A string rather than a `Param` array, because `clap.parseParamsComptime` sizes its result from
/// the string: returning the array from here would need its length, and computing that by calling
/// back into this function is a cycle the compiler reports as exceeded branch quota.
fn usageFor(comptime command: Command) []const u8 {
    const extra = switch (command) {
        .add => args_mod.add_params,
        .set => args_mod.set_params,
        .remove => "    --name <str>           Name of the asset to remove.\n",
        .list => "",
        .manifest => "    --artifact-root <str>  Prefix every artifact_path with this directory.\n" ++
            "    -o, --output <str>     Where to write manifest.json.\n",
        .names => "    --atlas <str>...       Name of an atlas, paired with the --layout after it.\n" ++
            "    --layout <str>...      Layout file for the preceding --atlas.\n" ++
            "    -o, --output <str>     Where to write asset_names.zig.\n",
    };
    return common_usage ++ extra;
}

const common_usage =
    \\-h, --help              Show this help.
    \\    --registry <str>    Path to registry.json. Optional: defaults to the nearest one at
    \\                        or above the working directory. The build step passes it.
    \\
;

fn printHelp(io: std.Io, comptime command: Command, params: []const clap.Param(clap.Help)) !void {
    var buffer: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writer(io, &buffer);
    try out.interface.print("usage: asset_tool {s} [options]\n\n", .{@tagName(command)});
    try clap.help(&out.interface, clap.Help, params, .{});
    try out.interface.flush();
}

/// Collects an asset from the parsed flags and hands it to `ops.add`. The per-kind `inline for`
/// lives here because `metaDataFor` is generic over the kind; `ops.add` takes the built union.
fn addAsset(ctx: Context, parsed: anytype) !void {
    const chosen = try args_mod.chooseKind(parsed);

    const metadata = switch (chosen.kind) {
        inline else => |asset_kind| @unionInit(
            asset.MetaData,
            @tagName(asset_kind),
            try args_mod.metaDataFor(asset_kind, ctx.allocator, parsed),
        ),
    };

    const entry = try ops.add(ctx, .{
        .name = parsed.name,
        .source_path = chosen.path,
        .metadata = metadata,
    });
    try ops.echoEntry(ctx, entry, "added");
}

/// Changes an existing asset in place, keeping its uuid.
///
/// That is the whole reason it exists: the alternative is `remove` then `add`, which mints a new
/// uuid for what is the same asset — churning `asset_names.zig` and every generated constant for a
/// one-field correction. Fields whose flags are absent keep their current values rather than
/// reverting to defaults; see `args.metaDataPatch`.
fn setAsset(ctx: Context, parsed: anytype) !void {
    const name = parsed.name orelse return fail("set needs --name", .{});
    if (!args_mod.anyChangeGiven(parsed)) {
        return fail("set needs something to change; one of {s}", .{comptime args_mod.changeFlagList()});
    }

    var registry = try ops.load(ctx);
    const entry = registry.find(name) orelse
        return fail("no asset named '{s}' in the registry", .{name});

    if (parsed.@"source-path") |source_path| {
        try ops.requireSource(ctx, source_path);
        entry.source_path = source_path;
    }

    entry.metadata = switch (entry.metadata) {
        inline else => |current, kind| @unionInit(
            asset.MetaData,
            @tagName(kind),
            try args_mod.metaDataPatch(kind, ctx.allocator, parsed, current),
        ),
    };

    const updated = entry.*;
    try ops.write(ctx, registry);
    try ops.echoEntry(ctx, updated, "updated");
}

fn removeAsset(ctx: Context, parsed: anytype) !void {
    const name = parsed.name orelse return fail("remove needs --name", .{});
    try ops.remove(ctx, name);
    try print(ctx, "removed {s}\n", .{name});
}

fn listAssets(ctx: Context) !void {
    const registry = try ops.load(ctx);

    // One writer for the whole listing, flushed once.
    var out = ops.stdout(ctx);
    defer out.interface.flush() catch {};

    for (registry.entries.items) |entry| {
        try out.interface.print("{s: <24} {s: <8} {s}\n", .{
            entry.name,
            entry.kind().toString(),
            entry.source_path,
        });
    }
}

fn writeManifest(ctx: Context, parsed: anytype) !void {
    const out = parsed.output orelse return fail("manifest needs --output", .{});

    const registry = try ops.load(ctx);
    const root = if (parsed.@"artifact-root") |dir| try ops.absolute(ctx, dir) else null;
    const rendered_manifest = asset.Manifest.fromRegistry(ctx.allocator, registry, root) catch |err| {
        return fail("unable to build manifest from '{s}': {t}", .{ ctx.registry_path, err });
    };

    var rendered: std.Io.Writer.Allocating = .init(ctx.allocator);
    try rendered_manifest.write(&rendered.writer);
    try rendered.writer.writeByte('\n');
    try ops.writeFile(ctx, out, rendered.written());
}

fn writeNames(ctx: Context, parsed: anytype) !void {
    const out = parsed.output orelse return fail("names needs --output", .{});
    if (parsed.atlas.len != parsed.layout.len) {
        return fail("each --atlas needs exactly one --layout ({d} vs {d})", .{
            parsed.atlas.len,
            parsed.layout.len,
        });
    }

    const registry = try ops.load(ctx);

    var rendered: std.Io.Writer.Allocating = .init(ctx.allocator);
    try renderNames(ctx, &rendered.writer, registry, parsed.atlas, parsed.layout);
    try ops.writeFile(ctx, out, rendered.written());
}

/// A generated Zig file naming every asset in the registry, for the app to `@import`:
///
///     pub const test_texture: asset.TextureHandle = .fromInt(0x59872d1c…);
///
/// Referencing an asset by name means renaming or deleting it breaks the build, rather than
/// failing with `AssetNotFound` at run time. Handles are kind-typed rather than the `Handle` union,
/// so they pass straight into `Assets.texture`/`shaderCode` and using a shader name where a texture
/// is wanted is a compile error.
fn renderNames(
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

const usage =
    \\usage: asset_tool <command> [options]
    \\
    \\  add     Add an asset to the registry.
    \\  set     Change an existing asset, keeping its uuid.
    \\  remove  Remove an asset by name.
    \\  list    List every asset in the registry.
    \\
    \\  manifest, names   Generators driven by the build; not meant to be typed.
    \\
    \\Run `asset_tool <command> --help` for a command's options.
    \\
;

test {
    _ = @import("args.zig");
}

//! The asset pipeline's build-time executable: everything that touches `registry.json`, plus the
//! two generators that need an asset's *uuid* — `manifest` and `names`. A host binary because the
//! build cannot import `Registry` or `Manifest` itself (`CLAUDE.md` beside this file).
//!
//! `add`, `set`, `remove` and `list` are meant to be typed, through a project's `asset-reg` step: `egg9 build . asset-reg -- …`.
//! `manifest` and `names` are not: each is driven by a cached `Run` in `build/assets/assets.zig`.

const std = @import("std");
const clap = @import("clap");
const asset = @import("asset");

const args_mod = @import("args.zig");
const names = @import("names.zig");
const ops = @import("registry_ops");

const Context = ops.Context;
const command_line = @import("command_line.zig");
const fail = command_line.fail;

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
        var stderr = std.Io.File.stderr().writerStreaming(init.io, &buffer);
        diag.report(&stderr.interface, err) catch {};
        stderr.interface.flush() catch {};
        return fail("see `{s} --help`", .{@tagName(command)});
    };
    defer res.deinit();

    if (res.args.help != 0) return printHelp(init.io, command, &params);

    var problem: ops.Problem = .{};
    const ctx: Context = .{
        .allocator = allocator,
        .io = init.io,
        // Optional: without it the nearest `registry.json` at or above the working directory wins,
        // which is what lets the installed binary be run directly from inside the asset tree.
        .registry_path = try command_line.resolveRegistryPath(init.io, allocator, res.args.registry),
        .problem = &problem,
    };

    // Streaming, never `writer`: a positional writer writes from offset 0 of a redirected stdout
    // (`CLAUDE.md`). One writer for a command's output, flushed once it succeeded.
    var stdout_buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &stdout_buffer);
    const out = &stdout.interface;

    const done = switch (command) {
        .add => addAsset(ctx, out, res.args),
        .set => setAsset(ctx, out, res.args),
        .remove => removeAsset(ctx, out, res.args),
        .list => listAssets(ctx, out),
        .manifest => writeManifest(ctx, res.args),
        .names => writeNames(ctx, res.args),
    };
    // An operation's failure is a sentence and an error; the command line prints the one and exits.
    done catch |err| {
        if (problem.len > 0) return fail("{s}", .{problem.text()});
        return fail("{t}", .{err});
    };
    try out.flush();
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
        .names => "    --atlas <str>...       Name of an atlas, paired with the --atlas-source after it.\n" ++
            "    --atlas-source <str>...  Layout file for the preceding --atlas.\n" ++
            "    --scene <str>...       Name of a scene, paired with the --scene-source after it.\n" ++
            "    --scene-source <str>...  Source file for the preceding --scene.\n" ++
            "    --prefab <str>...      Name of a prefab, paired with the --prefab-source after it.\n" ++
            "    --prefab-source <str>...  Source file for the preceding --prefab.\n" ++
            "    --animator <str>...    Name of an animator, paired with the --animator-source after it.\n" ++
            "    --animator-source <str>...  Source file for the preceding --animator.\n" ++
            "    --rig <str>...         Name of a rig, paired with the --rig-source after it.\n" ++
            "    --rig-source <str>...  Source file for the preceding --rig.\n" ++
            "    --rig-clip <str>...    Name of a rig clip, paired with the --rig-clip-source after it.\n" ++
            "    --rig-clip-source <str>...  Source file for the preceding --rig-clip.\n" ++
            "    --collections <str>... Name of a scene with collections, paired with the --collections-source after it.\n" ++
            "    --collections-source <str>...  Collections file for the preceding --collections.\n" ++
            "    --key <str>            Not read: what keys the build's output directory.\n" ++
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
    var out = std.Io.File.stdout().writerStreaming(io, &buffer);
    try out.interface.print("usage: asset_registry {s} [options]\n\n", .{@tagName(command)});
    try clap.help(&out.interface, clap.Help, params, .{});
    try out.interface.flush();
}

/// Collects an asset from the parsed flags and hands it to `ops.add`. The per-kind `inline for`
/// lives here because `makeMetaData` is generic over the kind; `ops.add` takes the built union.
fn addAsset(ctx: Context, out: *std.Io.Writer, parsed: anytype) !void {
    const chosen = args_mod.chooseKind(parsed);

    const metadata = switch (chosen.kind) {
        inline else => |asset_kind| @unionInit(
            asset.MetaData,
            @tagName(asset_kind),
            try args_mod.makeMetaData(asset_kind, ctx.allocator, parsed),
        ),
    };

    const entry = try ops.add(ctx, .{
        .name = parsed.name,
        .source_path = chosen.path,
        .metadata = metadata,
    });
    try ops.echoEntry(out, entry, "added");
}

/// Collects a change from the parsed flags and hands it to `ops.set`. Fields whose flags are absent
/// keep their current values rather than reverting to defaults (`args.makeMetaDataPatch`), so the patch is
/// made against the entry as it is; the per-kind `inline for` lives here, as `addAsset`'s does.
fn setAsset(ctx: Context, out: *std.Io.Writer, parsed: anytype) !void {
    const name = parsed.name orelse return fail("set needs --name", .{});
    if (!args_mod.hasChange(parsed)) {
        return fail("set needs something to change; one of {s}", .{comptime args_mod.changeFlagList()});
    }

    const current = try ops.find(ctx, name);
    const metadata = switch (current.metadata) {
        inline else => |values, kind| @unionInit(
            asset.MetaData,
            @tagName(kind),
            try args_mod.makeMetaDataPatch(kind, ctx.allocator, parsed, values),
        ),
    };
    const updated = try ops.set(ctx, name, .{ .source_path = parsed.@"source-path", .metadata = metadata });
    try ops.echoEntry(out, updated, "updated");
}

fn removeAsset(ctx: Context, out: *std.Io.Writer, parsed: anytype) !void {
    const name = parsed.name orelse return fail("remove needs --name", .{});
    try ops.remove(ctx, name);
    try out.print("removed {s}\n", .{name});
}

fn listAssets(ctx: Context, out: *std.Io.Writer) !void {
    const registry = try ops.load(ctx);
    // The kinds' column as wide as the longest kind's name, so every row lines up.
    const kind_width = comptime width: {
        var widest: usize = 0;
        for (std.meta.fieldNames(asset.Kind)) |name| widest = @max(widest, name.len);
        break :width widest;
    };
    for (registry.entries.items) |entry| {
        try out.print("{[name]s: <24} {[kind]s: <[kind_width]} {[source]s}\n", .{
            .name = entry.name,
            .kind = entry.kind().toString(),
            .kind_width = kind_width,
            .source = entry.source_path,
        });
    }
}

fn writeManifest(ctx: Context, parsed: anytype) !void {
    const output = parsed.output orelse return fail("manifest needs --output", .{});

    const registry = try ops.load(ctx);
    const root = if (parsed.@"artifact-root") |dir| try ops.makeAbsolute(ctx, dir) else null;
    const rendered_manifest = asset.Manifest.fromRegistry(ctx.allocator, registry, root) catch |err| {
        return fail("unable to build manifest from '{s}': {t}", .{ ctx.registry_path, err });
    };

    var rendered: std.Io.Writer.Allocating = .init(ctx.allocator);
    try rendered_manifest.write(&rendered.writer);
    try rendered.writer.writeByte('\n');
    try ops.writeFile(ctx, output, rendered.written());
}

fn writeNames(ctx: Context, parsed: anytype) !void {
    const output = parsed.output orelse return fail("names needs --output", .{});
    if (parsed.atlas.len != parsed.@"atlas-source".len) {
        return fail("each --atlas needs exactly one --atlas-source ({d} vs {d})", .{
            parsed.atlas.len,
            parsed.@"atlas-source".len,
        });
    }

    if (parsed.scene.len != parsed.@"scene-source".len) {
        return fail("each --scene needs exactly one --scene-source ({d} vs {d})", .{
            parsed.scene.len,
            parsed.@"scene-source".len,
        });
    }

    if (parsed.prefab.len != parsed.@"prefab-source".len) {
        return fail("each --prefab needs exactly one --prefab-source ({d} vs {d})", .{
            parsed.prefab.len,
            parsed.@"prefab-source".len,
        });
    }

    if (parsed.animator.len != parsed.@"animator-source".len) {
        return fail("each --animator needs exactly one --animator-source ({d} vs {d})", .{
            parsed.animator.len,
            parsed.@"animator-source".len,
        });
    }

    if (parsed.rig.len != parsed.@"rig-source".len) {
        return fail("each --rig needs exactly one --rig-source ({d} vs {d})", .{
            parsed.rig.len,
            parsed.@"rig-source".len,
        });
    }

    if (parsed.@"rig-clip".len != parsed.@"rig-clip-source".len) {
        return fail("each --rig-clip needs exactly one --rig-clip-source ({d} vs {d})", .{
            parsed.@"rig-clip".len,
            parsed.@"rig-clip-source".len,
        });
    }

    if (parsed.collections.len != parsed.@"collections-source".len) {
        return fail("each --collections needs exactly one --collections-source ({d} vs {d})", .{
            parsed.collections.len,
            parsed.@"collections-source".len,
        });
    }

    const registry = try ops.load(ctx);

    var rendered: std.Io.Writer.Allocating = .init(ctx.allocator);
    try names.renderNames(ctx, &rendered.writer, registry, .{
        .atlases = .{ .names = parsed.atlas, .paths = parsed.@"atlas-source" },
        .scenes = .{ .names = parsed.scene, .paths = parsed.@"scene-source" },
        .prefabs = .{ .names = parsed.prefab, .paths = parsed.@"prefab-source" },
        .collections = .{ .names = parsed.collections, .paths = parsed.@"collections-source" },
        .animators = .{ .names = parsed.animator, .paths = parsed.@"animator-source" },
        .rigs = .{ .names = parsed.rig, .paths = parsed.@"rig-source" },
        .rig_clips = .{ .names = parsed.@"rig-clip", .paths = parsed.@"rig-clip-source" },
    });
    // The build runs this on every build (`assetNames`): bytes already there are not written again,
    // so the file keeps its stat and what compiles it stays cached.
    const bytes = rendered.written();
    const current = std.Io.Dir.cwd().readFileAlloc(ctx.io, output, ctx.allocator, .limited(bytes.len + 1)) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => null,
    };
    if (current == null or !std.mem.eql(u8, current.?, bytes)) try ops.writeFile(ctx, output, bytes);
}

const usage =
    \\usage: asset_registry <command> [options]
    \\
    \\  add     Add an asset to the registry.
    \\  set     Change an existing asset, keeping its uuid.
    \\  remove  Remove an asset by name.
    \\  list    List every asset in the registry.
    \\
    \\  manifest, names   Generators driven by the build; not meant to be typed.
    \\
    \\Run `asset_registry <command> --help` for a command's options.
    \\
;

test {
    _ = @import("args.zig");
    _ = @import("names.zig");
    _ = @import("command_line.zig");
}

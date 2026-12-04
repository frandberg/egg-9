//! The project generator: a new project's directory — a build on egg-9 by path, a game with empty
//! callbacks, a registry and a first scene — ready for the editor to open and build.
//!
//! Typed, through `zig build new-project -- <dir> --name=<Name>` in egg-9, which passes `--engine`
//! (its own root); the editor's New project runs the same command. What the files are is
//! `scaffold.zig`'s; this parses the command line and writes them. See `CLAUDE.md`.

const std = @import("std");
const clap = @import("clap");

const scaffold = @import("scaffold.zig");

const usage =
    \\-h, --help                     Show this help.
    \\    --name <str>               The game's name: letters, digits, _ and -, starting with a letter.
    \\    --bundle-identifier <str>  Reverse-DNS, unique to the game (default com.example.<name>).
    \\    --engine <str>             egg-9's root, which the project depends on by path.
    \\<str>                          The directory to make the project in: new, or empty.
    \\
;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;

    var iter = try init.minimal.args.iterateAllocator(arena);
    _ = iter.next(); // exe
    const params = comptime clap.parseParamsComptime(usage);
    var diag: clap.Diagnostic = .{};
    var res = clap.parseEx(clap.Help, &params, clap.parsers.default, &iter, .{
        .allocator = arena,
        .diagnostic = &diag,
    }) catch |err| {
        var buffer: [512]u8 = undefined;
        var stderr = std.Io.File.stderr().writerStreaming(io, &buffer);
        diag.report(&stderr.interface, err) catch {};
        stderr.interface.flush() catch {};
        fail("see --help", .{});
    };
    defer res.deinit();
    if (res.args.help != 0) fail("usage: zig build new-project -- <dir> --name=<Name>\n\n{s}", .{usage});

    const dir = if (res.positionals[0]) |given| given else fail("which directory? usage: zig build new-project -- <dir> --name=<Name>", .{});
    const name = res.args.name orelse fail("a project needs --name", .{});
    const engine = res.args.engine orelse fail("--engine is egg-9's root, passed by `zig build new-project`", .{});

    const names = scaffold.deriveNames(arena, name, res.args.@"bundle-identifier") catch |err| switch (err) {
        error.NameInvalid => fail("'{s}' is not a name: letters, digits, _ and -, starting with a letter", .{name}),
        error.NameTooLong => fail("'{s}' is longer than {d} characters, the most a Zig package name holds", .{ name, scaffold.max_package_name_len }),
        error.NameIsKeyword => fail("'{s}' lowercased is a Zig keyword, which no package may be named", .{name}),
        error.BundleIdentifierInvalid => fail("'{s}' is not a bundle identifier: letters, digits and -, in parts joined by .", .{res.args.@"bundle-identifier".?}),
        error.OutOfMemory => return error.OutOfMemory,
    };

    const cwd_path = try std.process.currentPathAlloc(io, arena);
    const root = try std.fs.path.resolve(arena, &.{ cwd_path, dir });
    const engine_root = try std.fs.path.resolve(arena, &.{ cwd_path, engine });
    try requireEmpty(io, root);

    const engine_path = try scaffold.makeEnginePath(arena, root, engine_root);

    var seed: [8]u8 = undefined;
    io.random(&seed);
    var prng: std.Random.DefaultPrng = .init(std.mem.readInt(u64, &seed, .little));
    const files = try scaffold.makeFiles(arena, prng.random(), names, engine_path);

    var project = try std.Io.Dir.cwd().createDirPathOpen(io, root, .{});
    defer project.close(io);
    for (files) |file| {
        if (std.fs.path.dirname(file.path)) |parent| try project.createDirPath(io, parent);
        project.writeFile(io, .{ .sub_path = file.path, .data = file.bytes }) catch |err|
            fail("cannot write '{s}' in '{s}': {t}", .{ file.path, root, err });
    }

    var buffer: [512]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(io, &buffer);
    try stdout.interface.print(
        \\Made {s} in {s}, on egg-9 at {s}.
        \\  zig build editor -- {s}   in egg-9: the editor, on it
        \\  egg9 build {s} run          the game, by the editor's egg9 (zig-out/bin/ in egg-9)
        \\
    , .{ names.name, root, engine_path, root, root });
    try stdout.interface.flush();
}

/// A project is made only where nothing is: a directory that does not exist yet, or an empty one.
/// Writing over a directory's files would lose whatever was there.
fn requireEmpty(io: std.Io, root: []const u8) !void {
    var dir = std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true }) catch |err| switch (err) {
        error.FileNotFound => return,
        else => fail("cannot open '{s}': {t}", .{ root, err }),
    };
    defer dir.close(io);
    var entries = dir.iterate();
    if (try entries.next(io) != null) fail("'{s}' is not empty; a project is made in a new or empty directory", .{root});
}

/// Says why and exits: a refusal is the answer to what was typed, not a fault, so no error trace.
fn fail(comptime fmt: []const u8, fmt_args: anytype) noreturn {
    std.debug.print("new-project: " ++ fmt ++ "\n", fmt_args);
    std.process.exit(1);
}

test {
    _ = @import("scaffold.zig");
}

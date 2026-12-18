//! `egg9`, the editor's command line. Its own install is its too: `egg9 system-install` installs a
//! portable editor on the system (`system_install.zig`).
//!
//! Mostly, a project built as the editor builds it, with no window, for CI, scripts and a terminal. `egg9 build <project> [zig build arguments…]` runs `zig build` in the
//! project with the build tools installed beside it (`project/tools.zig`), as the editor hands them to
//! every build it runs — and, for a project naming egg-9 by URL, its fork onto the egg-9 `egg9` was built
//! from (`tools.findForkFlag`) — and exits as the build does:
//!
//! ```sh
//! egg9 build ../egg9-examples run
//! egg9 build . export --prefix out
//! egg9 build . asset-reg -- add --texture=textures/hero.png --color-space=srgb
//! ```
//!
//! **The build ends with what started `egg9`.** Once its parent is gone — the editor, which runs every
//! build of a project through it, crashed or was force quit — `egg9` interrupts the build as Ctrl+C
//! would, so `zig build --watch` and the build runner it starts never outlive the editor
//! (`editor/CLAUDE.md`).

const std = @import("std");
const options = @import("editor_options");
const tools = @import("project/tools.zig");
const system_install = @import("system_install.zig");

const usage =
    \\usage: egg9 build <project> [zig build arguments…]
    \\       egg9 system-install [--checkout <dir>] [--to <dir>] [--allow-dirty]
    \\
;

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    if (args.len >= 2 and std.mem.eql(u8, args[1], "system-install")) return system_install.systemInstall(arena, io, args[2..]);
    if (args.len < 3 or !std.mem.eql(u8, args[1], "build")) {
        std.debug.print(usage, .{});
        return 2;
    }
    const flags = tools.findFlags(arena, io) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            std.debug.print("egg9: cannot find the build tools beside it: {t}\n", .{err});
            return 1;
        },
    };
    const engine_root = tools.resolveFromExecutable(arena, io, options.engine_root) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            std.debug.print("egg9: cannot find egg-9 from where it is: {t}\n", .{err});
            return 1;
        },
    };
    const zig = try tools.resolveFromExecutable(arena, io, options.zig_exe);
    const fork = try tools.findForkFlag(init.gpa, arena, io, args[2], engine_root);
    const forked: []const []const u8 = if (fork) |flag| &.{flag} else &.{};
    const argv = try buildCommand(arena, zig, try std.mem.concat(arena, []const u8, &.{ &flags, forked }), args[3..]);
    // Its parent before the build starts, so a parent gone before the watch begins is seen too.
    const parent = std.posix.getppid();
    var child = std.process.spawn(io, .{ .argv = argv, .cwd = .{ .path = args[2] } }) catch |err| {
        std.debug.print("egg9: cannot run {s} in {s}: {t}\n", .{ zig, args[2], err });
        return 1;
    };
    // Detached: it ends with the process, once the build has.
    const watch = std.Thread.spawn(.{}, interruptOnOrphaned, .{ io, parent, child.id.? }) catch |err| {
        std.debug.print("egg9: cannot watch for its parent ending: {t}\n", .{err});
        child.kill(io);
        return 1;
    };
    watch.detach();
    return switch (try child.wait(io)) {
        .exited => |code| code,
        else => 1,
    };
}

/// Interrupt `build` once this process is no longer `parent`'s — its parent ended, and it was handed to
/// another — as Ctrl+C would: `zig build` passes an interrupt on to the build runner it starts, which
/// a build killed outright leaves running.
fn interruptOnOrphaned(io: std.Io, parent: std.posix.pid_t, build: std.posix.pid_t) void {
    while (std.posix.getppid() == parent) {
        io.sleep(.fromMilliseconds(250), .awake) catch return;
    }
    std.posix.kill(build, .INT) catch {};
}

/// `zig build`, the tools' options, then `given`: the options first, since what follows a `--` in
/// `given` is a step's own arguments.
fn buildCommand(allocator: std.mem.Allocator, zig: []const u8, flags: []const []const u8, given: []const []const u8) std.mem.Allocator.Error![]const []const u8 {
    const argv = try allocator.alloc([]const u8, 2 + flags.len + given.len);
    argv[0..2].* = .{ zig, "build" };
    @memcpy(argv[2..][0..flags.len], flags);
    @memcpy(argv[2 + flags.len ..], given);
    return argv;
}

test {
    _ = system_install;
}

test "the tools' options come before what was given, so a step's arguments after -- stay its own" {
    const argv = try buildCommand(std.testing.allocator, "/z/zig", &.{ "-Dmr_glsl=/e/mr_glsl", "-Dfingerprint=/e/fingerprint" }, &.{ "asset-reg", "--", "list" });
    defer std.testing.allocator.free(argv);
    const expected = [_][]const u8{ "/z/zig", "build", "-Dmr_glsl=/e/mr_glsl", "-Dfingerprint=/e/fingerprint", "asset-reg", "--", "list" };
    try std.testing.expectEqual(expected.len, argv.len);
    for (expected, argv) |want, got| try std.testing.expectEqualStrings(want, got);
}

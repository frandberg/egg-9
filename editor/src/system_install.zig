//! `egg9 system-install`: the portable editor installed on the system (`editor/CLAUDE.md`, "Installed
//! on the system"). It installs the app its own `egg9` is in — a portable install's bundle, built in
//! `zig-out` — into `/Applications` or `--to`. Run by `zig build system-install`, which passes the
//! checkout it was built from: one with changes not committed is refused unless `--allow-dirty`, so
//! what is installed is a commit, recorded beside it (`Record`, `Contents/Resources/install.json`).
//! The bundle is copied next to the installed one, then the two swapped in one rename (`renamex_np`'s
//! `RENAME_SWAP`), so an editor running from it is never left half replaced, and the old one deleted.
//! An installed editor is updated by installing a newer one the same way.

const std = @import("std");

const log_prefix = "egg9: ";

/// What an installed editor was built from, written beside it at install.
pub const Record = struct {
    /// The commit, or `unknown` for an install from no checkout.
    commit: []const u8 = "unknown",
    /// Installed with changes not committed (`--allow-dirty`): not quite `commit`.
    dirty: bool = false,
};

/// The record's path in a bundle.
const record_path = "Contents/Resources/install.json";

/// `egg9 system-install [--checkout <dir>] [--to <dir>] [--allow-dirty]`.
pub fn systemInstall(arena: std.mem.Allocator, io: std.Io, args: []const []const u8) !u8 {
    var checkout: ?[]const u8 = null;
    var to: []const u8 = "/Applications";
    var allow_dirty = false;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--allow-dirty")) {
            allow_dirty = true;
        } else if (i + 1 < args.len and std.mem.eql(u8, args[i], "--checkout")) {
            i += 1;
            checkout = args[i];
        } else if (i + 1 < args.len and std.mem.eql(u8, args[i], "--to")) {
            i += 1;
            to = args[i];
        } else return usage("system-install [--checkout <dir>] [--to <dir>] [--allow-dirty]");
    }
    const bundle = try findOwnBundle(arena, io) orelse {
        print("system-install installs the portable editor this egg9 is part of, and this one is not in an app: build with -Deditor-kind=portable", .{});
        return 1;
    };

    var record: Record = .{};
    if (checkout) |dir| {
        const status = git(arena, io, dir, &.{ "status", "--porcelain" }) orelse {
            print("cannot read the state of {s} with git", .{dir});
            return 1;
        };
        record.dirty = status.len != 0;
        if (record.dirty and !allow_dirty) {
            print("{s} has changes not committed:\n{s}\nCommit them, or pass -Dallow-dirty to install them anyway.", .{ dir, status });
            return 1;
        }
        record.commit = git(arena, io, dir, &.{ "rev-parse", "HEAD" }) orelse "unknown";
    }
    return install(arena, io, bundle, to, record);
}

/// `bundle` copied into `to` with `record`, swapped with the one there if there is one.
fn install(arena: std.mem.Allocator, io: std.Io, bundle: []const u8, to: []const u8, record: Record) !u8 {
    const name = std.fs.path.basename(bundle);
    const target = try std.fs.path.join(arena, &.{ to, name });
    const staging = try std.fs.path.join(arena, &.{ to, try std.fmt.allocPrint(arena, ".{s}.installing", .{name}) });
    const cwd = std.Io.Dir.cwd();
    // What an install interrupted before its swap left.
    cwd.deleteTree(io, staging) catch {};

    // `ditto` copies a bundle whole, as the Finder does: modes, links and extended attributes.
    if (!try runInherited(io, &.{ "/usr/bin/ditto", bundle, staging })) {
        print("cannot copy {s} into {s}", .{ bundle, to });
        return 1;
    }
    const record_json = try std.json.Stringify.valueAlloc(arena, record, .{ .whitespace = .indent_2 });
    try cwd.writeFile(io, .{ .sub_path = try std.fs.path.join(arena, &.{ staging, record_path }), .data = record_json });

    const previous = readRecord(arena, io, target);
    const exists = if (cwd.access(io, target, .{})) true else |_| false;
    if (exists) {
        if (renamex_np(try arena.dupeSentinel(u8, staging, 0), try arena.dupeSentinel(u8, target, 0), rename_swap) != 0) {
            print("cannot swap the new {s} into {s}", .{ name, to });
            cwd.deleteTree(io, staging) catch {};
            return 1;
        }
        // The swap left the old one where the new one was staged.
        cwd.deleteTree(io, staging) catch |err| print("installed, but cannot remove the old one at {s}: {t}", .{ staging, err });
    } else {
        try std.Io.Dir.renameAbsolute(staging, target, io);
    }

    const was = if (previous) |old| try std.fmt.allocPrint(arena, " (was {s})", .{short(old.commit)}) else "";
    print("installed {s} at {s}{s} in {s}{s}", .{ name, short(record.commit), if (record.dirty) " with changes not committed" else "", to, was });
    return 0;
}

/// The app bundle the running executable is in — `<name>.app/Contents/MacOS/egg9` — or `null` for a
/// default install.
fn findOwnBundle(arena: std.mem.Allocator, io: std.Io) !?[]const u8 {
    return bundleOf(try std.process.executableDirPathAlloc(io, arena));
}

fn bundleOf(exe_dir: []const u8) ?[]const u8 {
    if (!std.mem.eql(u8, std.fs.path.basename(exe_dir), "MacOS")) return null;
    const contents = std.fs.path.dirname(exe_dir) orelse return null;
    if (!std.mem.eql(u8, std.fs.path.basename(contents), "Contents")) return null;
    const bundle = std.fs.path.dirname(contents) orelse return null;
    return if (std.mem.endsWith(u8, bundle, ".app")) bundle else null;
}

test "an executable in an app bundle's MacOS directory is that bundle's, and one elsewhere no bundle's" {
    try std.testing.expectEqualStrings("/Applications/egg-9 Editor.app", bundleOf("/Applications/egg-9 Editor.app/Contents/MacOS").?);
    try std.testing.expectEqual(@as(?[]const u8, null), bundleOf("/Users/a/dev/egg-9/zig-out/bin"));
}

/// The record installed with the bundle at `bundle`, or `null` for none or one unreadable.
fn readRecord(arena: std.mem.Allocator, io: std.Io, bundle: []const u8) ?Record {
    const path = std.fs.path.join(arena, &.{ bundle, record_path }) catch return null;
    const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(64 << 10)) catch return null;
    return std.json.parseFromSliceLeaky(Record, arena, bytes, .{ .ignore_unknown_fields = true }) catch null;
}

/// `git -C <dir> <args…>`'s output, trimmed, or `null` if it failed.
fn git(arena: std.mem.Allocator, io: std.Io, dir: []const u8, args: []const []const u8) ?[]const u8 {
    const argv = std.mem.concat(arena, []const u8, &.{ &.{ "git", "-C", dir }, args }) catch return null;
    const result = std.process.run(arena, io, .{ .argv = argv }) catch return null;
    if (!result.term.success()) return null;
    return std.mem.trim(u8, result.stdout, " \t\r\n");
}

/// `argv` run with this process's output, so its errors show; whether it succeeded.
fn runInherited(io: std.Io, argv: []const []const u8) !bool {
    var child = std.process.spawn(io, .{ .argv = argv }) catch |err| {
        print("cannot run {s}: {t}", .{ argv[0], err });
        return false;
    };
    return (try child.wait(io)).success();
}

/// A commit's first twelve characters, as git shows one.
fn short(commit: []const u8) []const u8 {
    return commit[0..@min(commit.len, 12)];
}

fn print(comptime format: []const u8, args: anytype) void {
    std.debug.print(log_prefix ++ format ++ "\n", args);
}

fn usage(comptime line: []const u8) u8 {
    print("usage: egg9 " ++ line, .{});
    return 2;
}

/// macOS's rename with flags: `RENAME_SWAP` exchanges two paths in one step.
extern "c" fn renamex_np(from: [*:0]const u8, to: [*:0]const u8, flags: c_uint) c_int;
const rename_swap: c_uint = 0x2;

//! What the command line is that the registry operations are not: its failure, which ends the process,
//! and the registry it acts on when none is named. The operations (`registry_ops`) never end a
//! process — the editor writes through them too.

const std = @import("std");

/// The command line's failure: the message, and the process ends — an authoring or build-script error,
/// surfaced rather than recovered from. For the command line's own parsing and `resolveRegistryPath`;
/// an operation's failure is an error and its `Problem`'s sentence, which `main.zig` prints through
/// this.
pub fn fail(comptime fmt: []const u8, fmt_args: anytype) noreturn {
    std.debug.print("asset_registry: " ++ fmt ++ "\n", fmt_args);
    std.process.exit(1);
}

/// The registry this invocation acts on: `--registry=<path>` when given, else the nearest
/// `registry.json` at or above the working directory.
///
/// The upward search is what makes the installed binary usable on its own — `cd` into the asset tree
/// and every command finds the registry with no flag, and asset paths tab-complete, since the shell
/// stands in the anchor the stored paths are relative to. Upward, not a scan downward, so it cannot
/// pick the wrong registry when a project has several: the first match is the one you are standing in.
pub fn resolveRegistryPath(io: std.Io, allocator: std.mem.Allocator, given: ?[]const u8) std.mem.Allocator.Error![]const u8 {
    if (given) |path| return path;

    var dir: []const u8 = std.process.currentPathAlloc(io, allocator) catch |err| {
        return fail("unable to read the working directory: {t}", .{err});
    };

    while (true) {
        const candidate = try std.fs.path.join(allocator, &.{ dir, "registry.json" });
        if (std.Io.Dir.cwd().access(io, candidate, .{})) |_| return candidate else |_| {}
        dir = std.fs.path.dirname(dir) orelse break;
    }

    return fail(
        \\no registry.json at or above the working directory
        \\  run this from inside the asset directory, or pass --registry=<path>
    , .{});
}

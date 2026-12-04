//! The game, loaded from the library its project builds (`game-library`, `application.library`): what
//! Play plays, and what the editor reloads when the game's code is rebuilt — so the editor stays open
//! while the game is edited.
//!
//! **Loaded from a copy in a directory of its own.** macOS and Linux hand back the library they already
//! have open for a path, however the file under it changed, and Windows locks a loaded DLL against the
//! next build: so each load copies the built library into a fresh directory, `.loaded/<n>/`, beside it,
//! under its own name, and the directory is deleted when it is unloaded. On Windows the `.pdb` the DLL
//! names goes into the same directory, and the DLL's record of it is cut to the bare file name
//! (`utils.pe`), so a debugger finds the copy beside the DLL and never holds the built `.pdb` open
//! against the next build.
//!
//! **Refused unless built as the editor was** — the same compiler, target, mode and engine sources, by
//! the fingerprint each carries (`build/CLAUDE.md`). Within one fingerprint, Zig's layouts are trusted
//! to match across the two binaries; outside it nothing is, so a library from another engine is never
//! called, with the reason in the status line.
//!
//! **Unloaded only once the game is stopped.** The game's code, and everything it handed out — its
//! error names, its `GameApi` — live in the library: no pointer into it may outlive play.

const std = @import("std");
const builtin = @import("builtin");
const engine = @import("egg-9");
const application = @import("application");

const GameApi = application.library.GameApi;
/// What built the editor, which a library's must equal: made by the editor's build
/// (`build/internal/fingerprint.zig`).
const fingerprint = @import("fingerprint").fingerprint;
const log = std.log.scoped(.editor);
const game_log = std.log.scoped(.game);

const GameLibrary = @This();

library: engine.utils.DynamicLibrary,
api: *const GameApi,
/// The directory holding the copy loaded, deleted when unloaded. Owned.
directory: []u8,

/// What `load` fails with: no library built at the path, its copy made and opened, one that is no game
/// library, one built with another fingerprint than the editor's, and out of memory.
pub const LoadError = std.mem.Allocator.Error || std.Io.Dir.CreateDirPathError || std.Io.Dir.CopyFileError || engine.utils.DynamicLibrary.OpenError || error{ LibraryNotBuilt, GameLibraryUnrecognized, FingerprintMismatch };

/// The library built at `path`, loaded from a fresh copy beside it, checked and installed.
pub fn load(allocator: std.mem.Allocator, io: std.Io, path: []const u8) LoadError!GameLibrary {
    const cwd = std.Io.Dir.cwd();
    cwd.access(io, path, .{}) catch return error.LibraryNotBuilt;
    const built_directory = std.fs.path.dirname(path) orelse ".";
    const directory = try std.fmt.allocPrint(allocator, "{s}/.loaded/{d}", .{ built_directory, std.Io.Clock.real.now(io).nanoseconds });
    errdefer allocator.free(directory);
    try cwd.createDirPath(io, directory);
    errdefer cwd.deleteTree(io, directory) catch {};
    const copy = try std.fs.path.join(allocator, &.{ directory, std.fs.path.basename(path) });
    defer allocator.free(copy);
    try cwd.copyFile(path, cwd, copy, io, .{});
    if (builtin.os.tag == .windows) copyDebugInfo(allocator, io, built_directory, directory, copy);

    var library = try engine.utils.DynamicLibrary.open(allocator, copy);
    errdefer library.close();
    const entry = library.lookup(*const fn () callconv(.c) *const GameApi, application.library.entry_symbol) orelse return error.GameLibraryUnrecognized;
    const api = entry();
    if (!std.mem.eql(u8, api.fingerprint, fingerprint)) {
        log.warn("{s} was built as {s}, the editor as {s}: rebuild the editor or the game", .{ path, api.fingerprint, fingerprint });
        return error.FingerprintMismatch;
    }
    api.install(&host);
    return .{ .library = library, .api = api, .directory = directory };
}

/// The `.pdb` the copied DLL at `copy` names, copied from beside the built DLL into `directory`, and
/// the copy's record of it cut to the bare name. Without it the game still loads and runs; a debugger
/// then has no symbols for it, so a failure is a warning.
fn copyDebugInfo(allocator: std.mem.Allocator, io: std.Io, built_directory: []const u8, directory: []const u8, copy: []const u8) void {
    const cwd = std.Io.Dir.cwd();
    const image = cwd.readFileAlloc(io, copy, allocator, .limited(1 << 30)) catch |err| return log.warn("cannot read {s} for its debug info: {t}", .{ copy, err });
    defer allocator.free(image);
    const pdb = (engine.utils.pe.stripDebugInfoPath(image) catch |err| return log.warn("{s}: {t}; its debug info is not copied", .{ copy, err })) orelse return;
    if (pdb.rewritten) {
        cwd.writeFile(io, .{ .sub_path = copy, .data = image }) catch |err| return log.warn("cannot rewrite {s}: {t}", .{ copy, err });
    }
    const from = std.fs.path.join(allocator, &.{ built_directory, pdb.name }) catch return;
    defer allocator.free(from);
    const to = std.fs.path.join(allocator, &.{ directory, pdb.name }) catch return;
    defer allocator.free(to);
    cwd.copyFile(from, cwd, to, io, .{}) catch |err| log.warn("cannot copy {s} beside the loaded game: {t}; no symbols for it", .{ from, err });
}

/// Close the library and delete its directory. Only once the game has stopped: its code is gone after.
pub fn unload(self: *GameLibrary, allocator: std.mem.Allocator, io: std.Io) void {
    self.library.close();
    std.Io.Dir.cwd().deleteTree(io, self.directory) catch |err| log.warn("cannot delete {s}: {t}", .{ self.directory, err });
    allocator.free(self.directory);
    self.* = undefined;
}

/// When the library at `path` was last built, as its file says, or `null` while there is none: what the
/// editor compares to see a rebuild.
pub fn readBuildTime(io: std.Io, path: []const u8) ?std.Io.Timestamp {
    const stat = std.Io.Dir.cwd().statFile(io, path, .{}) catch return null;
    return stat.mtime;
}

/// Copies left by an editor that did not unload them — one that crashed — deleted before the first
/// load: they are nobody's.
pub fn deleteStaleCopies(allocator: std.mem.Allocator, io: std.Io, path: []const u8) void {
    const directory = std.fs.path.join(allocator, &.{ std.fs.path.dirname(path) orelse ".", ".loaded" }) catch return;
    defer allocator.free(directory);
    std.Io.Dir.cwd().deleteTree(io, directory) catch {};
}

/// What the library is handed when it is loaded: the editor's error names, for what its interfaces
/// return to the game, and its log, which the game's lines go to.
const host: application.library.Host = .{
    .error_name = &engine.boundary.errorName,
    .log = &logFromGame,
};

/// A line the game logged, in the editor's log under `game`, at its own level, with its scope unless it
/// is the default one.
fn logFromGame(level: std.log.Level, scope: []const u8, message: []const u8) void {
    const separator = if (std.mem.eql(u8, scope, "default")) "" else ": ";
    const shown = if (separator.len == 0) "" else scope;
    switch (level) {
        .err => game_log.err("{s}{s}{s}", .{ shown, separator, message }),
        .warn => game_log.warn("{s}{s}{s}", .{ shown, separator, message }),
        .info => game_log.info("{s}{s}{s}", .{ shown, separator, message }),
        .debug => game_log.debug("{s}{s}{s}", .{ shown, separator, message }),
    }
}

test "a game library that was never built is refused by name, and nothing is made for it" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try std.fs.path.join(allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path, "libgame.so" });
    defer allocator.free(path);
    try std.testing.expectError(error.LibraryNotBuilt, load(allocator, io, path));
    // No copy beside it either.
    try std.testing.expectError(error.FileNotFound, tmp.dir.access(io, ".loaded", .{}));
}

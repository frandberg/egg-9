//! The game, loaded from the library its project builds (`game-library`, `application.library`): what
//! Play plays, and what the editor reloads when the game's code is rebuilt — so the editor stays open
//! while the game is edited.
//!
//! **Loaded from a copy under a fresh name.** macOS hands back the library it already has open for a
//! path, however the file under it changed, so each load copies the built library to a name of its own
//! (`<prefix>/lib/.loaded/`), and the copy is deleted when it is unloaded.
//!
//! **Refused unless built as the editor was** — the same compiler, target, mode and engine sources, by
//! the fingerprint each carries (`build/CLAUDE.md`). Within one fingerprint, Zig's layouts are trusted
//! to match across the two binaries; outside it nothing is, so a library from another engine is never
//! called, with the reason in the status line.
//!
//! **Unloaded only once the game is stopped.** The game's code, and everything it handed out — its
//! error names, its `GameApi` — live in the library: no pointer into it may outlive play.

const std = @import("std");
const engine = @import("egg-9");
const application = @import("application");

const GameApi = application.library.GameApi;
const log = std.log.scoped(.editor);
const game_log = std.log.scoped(.game);

const GameLibrary = @This();

library: engine.utils.DynamicLibrary,
api: *const GameApi,
/// The copy loaded, deleted when unloaded. Owned.
copy: []u8,

/// The library built at `path`, loaded from a fresh copy beside it, checked and installed.
pub fn load(allocator: std.mem.Allocator, io: std.Io, path: []const u8) !GameLibrary {
    const cwd = std.Io.Dir.cwd();
    cwd.access(io, path, .{}) catch return error.LibraryNotBuilt;
    const directory = try std.fs.path.join(allocator, &.{ std.fs.path.dirname(path) orelse ".", ".loaded" });
    defer allocator.free(directory);
    try cwd.createDirPath(io, directory);
    const copy = try std.fmt.allocPrint(allocator, "{s}/{d}-{s}", .{ directory, std.Io.Clock.real.now(io).nanoseconds, std.fs.path.basename(path) });
    errdefer allocator.free(copy);
    try cwd.copyFile(path, cwd, copy, io, .{});
    errdefer cwd.deleteFile(io, copy) catch {};

    var library = try engine.utils.DynamicLibrary.open(allocator, copy);
    errdefer library.close();
    const entry = library.lookup(*const fn () callconv(.c) *const GameApi, application.library.entry_symbol) orelse return error.NotAGameLibrary;
    const api = entry();
    if (!std.mem.eql(u8, api.fingerprint, application.library.fingerprint)) {
        log.err("{s} was built as {s}, the editor as {s}: rebuild the editor or the game", .{ path, api.fingerprint, application.library.fingerprint });
        return error.FingerprintMismatch;
    }
    api.install(&host);
    return .{ .library = library, .api = api, .copy = copy };
}

/// Close the library and delete its copy. Only once the game has stopped: its code is gone after.
pub fn unload(self: *GameLibrary, allocator: std.mem.Allocator, io: std.Io) void {
    self.library.close();
    std.Io.Dir.cwd().deleteFile(io, self.copy) catch |err| log.warn("cannot delete {s}: {t}", .{ self.copy, err });
    allocator.free(self.copy);
    self.* = undefined;
}

/// When the library at `path` was last built, as its file says, or `null` while there is none: what the
/// editor compares to see a rebuild.
pub fn findBuild(io: std.Io, path: []const u8) ?std.Io.Timestamp {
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

//! The game's libraries while a project is open: the one its build last made, loaded (`current`), and
//! those a play ran on before its code was swapped for a rebuilt one's (`retired`), kept loaded until it
//! stops — the game's state may point into any of them: a vtable, a literal, a function.

const std = @import("std");
const GameLibrary = @import("GameLibrary.zig");
const Status = @import("../ui/Status.zig");

const log = std.log.scoped(.editor);

const GameLibraries = @This();

allocator: std.mem.Allocator,
io: std.Io,
/// Where the game's library is installed: absolute, owned.
path: []u8,
/// What Play plays. `null` until one is built, or while one cannot be loaded.
current: ?GameLibrary = null,
retired: std.ArrayList(GameLibrary) = .empty,
/// The build of the library last loaded or refused, as its file's time: tried once each, so a library
/// refused — built by another engine — is not tried again until it is built again.
built: ?std.Io.Timestamp = null,

/// The libraries of the game installed at `path`, which this owns from here, with the copies an editor
/// that ended without unloading left beside it deleted, and none loaded yet (`loadBuilt`).
pub fn init(allocator: std.mem.Allocator, io: std.Io, path: []u8) GameLibraries {
    GameLibrary.deleteStaleCopies(allocator, io, path);
    return .{ .allocator = allocator, .io = io, .path = path };
}

/// Every library unloaded. After the game has stopped: its state may point into any of them.
pub fn deinit(self: *GameLibraries) void {
    self.releaseRetired();
    self.retired.deinit(self.allocator);
    if (self.current) |*library| library.unload(self.allocator, self.io);
    self.allocator.free(self.path);
}

/// The library as built now, loaded; `null`, with why in `status`, when it cannot be.
pub fn loadBuilt(self: *GameLibraries, status: *Status) ?GameLibrary {
    self.built = GameLibrary.readBuildTime(self.io, self.path);
    const loaded = GameLibrary.load(self.allocator, self.io, self.path) catch |err| {
        if (err == error.LibraryNotBuilt) {
            log.info("{s} is not built yet: it is loaded once its build finishes", .{self.path});
        } else status.set("cannot load the game ({t}): {s}", .{ err, self.path });
        return null;
    };
    log.info("loaded the game from {s}", .{self.path});
    return loaded;
}

/// The library loaded again when it was built again since it was last tried (`loadBuilt`); `null` when
/// it was not, or cannot be loaded. Loaded beside the current one, which this leaves as it is.
pub fn loadRebuilt(self: *GameLibraries, status: *Status) ?GameLibrary {
    const built = GameLibrary.readBuildTime(self.io, self.path) orelse return null;
    if (self.built) |tried| if (tried.nanoseconds == built.nanoseconds) return null;
    return self.loadBuilt(status);
}

/// `fresh` made the current library; the one it replaces, handed back for the caller to retire or
/// unload.
pub fn replace(self: *GameLibraries, fresh: GameLibrary) ?GameLibrary {
    const old = self.current;
    self.current = fresh;
    return old;
}

/// `library`, which a play still runs on, kept loaded until it stops (`releaseRetired`).
pub fn retire(self: *GameLibraries, library: GameLibrary) std.mem.Allocator.Error!void {
    try self.retired.append(self.allocator, library);
}

/// Every library a stopped play ran on before the one it ended on unloaded. After the game has stopped:
/// its state may have pointed into them.
pub fn releaseRetired(self: *GameLibraries) void {
    for (self.retired.items) |*library| library.unload(self.allocator, self.io);
    self.retired.clearRetainingCapacity();
}

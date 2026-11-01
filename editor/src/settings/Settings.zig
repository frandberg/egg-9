//! What the editor remembers between runs beside its window layout, which ImGui keeps itself: which
//! panels are closed, and the scenes opened last. Kept as JSON in the editor's settings directory
//! (`file.findPath`), read once and written whenever it changes, so a crash loses nothing
//! chosen before it.
//!
//! **Closed panels are listed, not open ones**, by title: a panel added later is open the first time,
//! and a title a later editor no longer has is ignored.

const std = @import("std");
const panels = @import("../ui/panels.zig");
const Recent = @import("Recent.zig");
const file = @import("file.zig");

const log = std.log.scoped(.editor);

const Settings = @This();

/// How many scenes File → Recent keeps, across every project.
pub const recent_kept = 8;

/// Where it is kept, or `null` when there is no settings directory: nothing is then remembered.
path: ?[:0]u8,
open: panels.Open = .initFill(true),
/// The scenes opened, most recent first, as absolute paths.
recent_scenes: Recent = .{ .kept = recent_kept },

/// The file's shape.
const File = struct {
    closed_panels: []const []const u8 = &.{},
    recent_scenes: []const []const u8 = &.{},
};

/// Read what `path` holds, owning `path` from here; a file that is missing or cannot be read leaves
/// every panel open and no scene remembered.
pub fn load(allocator: std.mem.Allocator, io: std.Io, path: ?[:0]u8) std.mem.Allocator.Error!Settings {
    var self: Settings = .{ .path = path };
    errdefer self.deinit(allocator);
    const file_path = path orelse return self;
    const bytes = try file.read(allocator, io, file_path) orelse return self;
    defer allocator.free(bytes);
    self.parse(allocator, bytes) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => {
            log.warn("{s} is not the editor's settings ({t}); starting afresh", .{ file_path, err });
            self.recent_scenes.clear(allocator);
            self.open = .initFill(true);
        },
    };
    return self;
}

pub fn deinit(self: *Settings, allocator: std.mem.Allocator) void {
    self.recent_scenes.deinit(allocator);
    if (self.path) |path| allocator.free(path);
}

fn parse(self: *Settings, allocator: std.mem.Allocator, bytes: []const u8) !void {
    const parsed = try std.json.parseFromSlice(File, allocator, bytes, .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    for (parsed.value.closed_panels) |closed| {
        for (std.enums.values(panels.Id)) |id| {
            if (panels.panel(id).closable and std.mem.eql(u8, closed, panels.title(id))) self.open.set(id, false);
        }
    }
    try self.recent_scenes.fill(allocator, parsed.value.recent_scenes);
}

/// `scene` opened: first among the recent ones, once, the oldest dropped past `recent_kept`.
pub fn rememberScene(self: *Settings, allocator: std.mem.Allocator, scene: []const u8) std.mem.Allocator.Error!void {
    try self.recent_scenes.remember(allocator, scene);
}

/// The recent scenes in `directory` or below it — a project's — most recent first.
pub fn findScenesIn(self: *const Settings, directory: []const u8) ScenesIn {
    return .{ .scenes = self.recent_scenes.paths.items, .directory = directory };
}

pub const ScenesIn = struct {
    scenes: []const [:0]u8,
    directory: []const u8,
    index: usize = 0,

    pub fn next(self: *ScenesIn) ?[:0]const u8 {
        while (self.index < self.scenes.len) {
            const scene = self.scenes[self.index];
            self.index += 1;
            if (isInside(scene, self.directory)) return scene;
        }
        return null;
    }
};

/// Whether `path` is in `directory` or below it.
fn isInside(path: []const u8, directory: []const u8) bool {
    if (!std.mem.startsWith(u8, path, directory)) return false;
    return path.len > directory.len and std.fs.path.isSep(path[directory.len]);
}

/// Write it back, all or nothing; a failure is logged and forgotten — the editor works on.
pub fn save(self: *const Settings, allocator: std.mem.Allocator, io: std.Io) void {
    const file_path = self.path orelse return;
    var closed: [std.enums.values(panels.Id).len][]const u8 = undefined;
    file.write(allocator, io, file_path, self.contents(&closed));
}

/// What the file holds, the closed panels' titles listed in `closed`.
fn contents(self: *const Settings, closed: *[std.enums.values(panels.Id).len][]const u8) File {
    var count: usize = 0;
    for (std.enums.values(panels.Id)) |id| if (!self.open.get(id)) {
        closed[count] = panels.title(id);
        count += 1;
    };
    return .{ .closed_panels = closed[0..count], .recent_scenes = self.recent_scenes.listed() };
}

test "closed panels and the recent scenes are saved and loaded back, in order" {
    const allocator = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try std.fs.path.joinZ(allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path, "editor-settings.json" });
    var settings: Settings = .{ .path = path };
    defer settings.deinit(allocator);
    settings.open.set(.log, false);
    for ([_][]const u8{ "/s/old.json", "/s/new.json" }) |scene| try settings.rememberScene(allocator, scene);
    settings.save(allocator, std.testing.io);

    var loaded = try Settings.load(allocator, std.testing.io, try allocator.dupeSentinel(u8, path, 0));
    defer loaded.deinit(allocator);
    try std.testing.expect(!loaded.open.get(.log));
    try std.testing.expect(loaded.open.get(.inspector));
    try std.testing.expectEqual(@as(usize, 2), loaded.recent_scenes.paths.items.len);
    try std.testing.expectEqualStrings("/s/new.json", loaded.recent_scenes.paths.items[0]);
    try std.testing.expectEqualStrings("/s/old.json", loaded.recent_scenes.paths.items[1]);
}

test "settings that cannot be read for want of memory are an error, never a fresh start" {
    // Each allocation of the read made to fail in turn. Read as a missing or broken file, they would
    // start afresh, and the next save would write that over what was remembered.
    const allocator = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try std.fs.path.joinZ(allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path, "editor-settings.json" });
    var saved: Settings = .{ .path = path };
    defer saved.deinit(allocator);
    saved.open.set(.log, false);
    try saved.rememberScene(allocator, "/s/level.json");
    saved.save(allocator, std.testing.io);

    var fail_index: usize = 0;
    while (true) : (fail_index += 1) {
        var failing = std.testing.FailingAllocator.init(allocator, .{ .fail_index = fail_index });
        const owned = failing.allocator().dupeSentinel(u8, path, 0) catch continue;
        var loaded = load(failing.allocator(), std.testing.io, owned) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        defer loaded.deinit(failing.allocator());
        try std.testing.expect(!failing.has_induced_failure);
        try std.testing.expect(!loaded.open.get(.log));
        try std.testing.expectEqual(@as(usize, 1), loaded.recent_scenes.paths.items.len);
        break;
    }
}

test "a panel title the editor does not have, or one that cannot be closed, is ignored" {
    const allocator = std.testing.allocator;
    var unknown: Settings = .{ .path = null };
    defer unknown.deinit(allocator);
    try unknown.parse(allocator, "{\"closed_panels\": [\"Timeline\", \"Hierarchy\", \"Viewport\"]}");
    try std.testing.expect(!unknown.open.get(.hierarchy));
    try std.testing.expect(unknown.open.get(.log));
    // The viewport cannot be closed, so a file saying so is ignored.
    try std.testing.expect(unknown.open.get(.viewport));
}

test "a project's recent scenes are the ones in its directory, most recent first" {
    const allocator = std.testing.allocator;
    var settings: Settings = .{ .path = null };
    defer settings.deinit(allocator);
    // Remembered oldest first: `/games/hop/b.json` is the most recent. `/games/hopper` is another
    // project whose name begins with this one's.
    for ([_][]const u8{ "/games/hop/scenes/a.json", "/games/hopper/scenes/c.json", "/elsewhere/d.json", "/games/hop/b.json" }) |scene| {
        try settings.rememberScene(allocator, scene);
    }
    var found = settings.findScenesIn("/games/hop");
    try std.testing.expectEqualStrings("/games/hop/b.json", found.next().?);
    try std.testing.expectEqualStrings("/games/hop/scenes/a.json", found.next().?);
    try std.testing.expectEqual(@as(?[:0]const u8, null), found.next());
}

//! The projects opened last: what File → Recent projects and the welcome list, and what the editor
//! opens on when it is named none. Kept as JSON in a settings directory of its own
//! (`layout.findSharedSettingsPath`), read once and written whenever a project is opened.

const std = @import("std");
const Recent = @import("Recent.zig");
const file = @import("file.zig");

const log = std.log.scoped(.editor);

const RecentProjects = @This();

/// How many are kept.
pub const kept = 8;

/// Where it is kept, or `null` when there is no settings directory: nothing is then remembered.
path: ?[:0]u8,
/// Each project's directory, absolute, most recent first.
projects: Recent = .{ .kept = kept },

const File = struct {
    recent_projects: []const []const u8 = &.{},
};

/// What `path` holds; a file missing or unreadable remembers nothing.
pub fn load(allocator: std.mem.Allocator, io: std.Io, path: ?[:0]u8) RecentProjects {
    var self: RecentProjects = .{ .path = path };
    const file_path = path orelse return self;
    const bytes = file.read(allocator, io, file_path) orelse return self;
    defer allocator.free(bytes);
    const parsed = std.json.parseFromSlice(File, allocator, bytes, .{ .ignore_unknown_fields = true }) catch |err| {
        log.warn("{s} is not a list of projects ({t}); starting afresh", .{ file_path, err });
        return self;
    };
    defer parsed.deinit();
    self.projects.fill(allocator, parsed.value.recent_projects) catch {};
    return self;
}

pub fn deinit(self: *RecentProjects, allocator: std.mem.Allocator) void {
    self.projects.deinit(allocator);
    if (self.path) |path| allocator.free(path);
}

/// `project` opened: first, once, and written.
pub fn remember(self: *RecentProjects, allocator: std.mem.Allocator, io: std.Io, project: []const u8) void {
    self.projects.remember(allocator, project) catch return;
    const file_path = self.path orelse return;
    file.write(allocator, io, file_path, File{ .recent_projects = self.projects.listed() });
}

test "the projects opened are written and read back, most recent first" {
    const allocator = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try std.fs.path.joinZ(allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path, "projects.json" });
    var recent: RecentProjects = .{ .path = path };
    defer recent.deinit(allocator);
    for ([_][]const u8{ "/games/a", "/games/b" }) |project| recent.remember(allocator, std.testing.io, project);

    var loaded = load(allocator, std.testing.io, try allocator.dupeSentinel(u8, path, 0));
    defer loaded.deinit(allocator);
    try std.testing.expectEqual(@as(usize, 2), loaded.projects.paths.items.len);
    try std.testing.expectEqualStrings("/games/b", loaded.projects.paths.items[0]);
    try std.testing.expectEqualStrings("/games/a", loaded.projects.paths.items[1]);
}

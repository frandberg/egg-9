//! The projects opened last: what File → Recent projects and the welcome list, and what the editor
//! opens on when it is named none. Kept as JSON in the editor's settings directory
//! (`file.findPath`), read once and written whenever a project is opened.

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

/// What `path` holds, owning `path` from here; a file missing or unreadable remembers nothing.
pub fn load(allocator: std.mem.Allocator, io: std.Io, path: ?[:0]u8) std.mem.Allocator.Error!RecentProjects {
    var self: RecentProjects = .{ .path = path };
    errdefer self.deinit(allocator);
    const file_path = path orelse return self;
    const bytes = try file.read(allocator, io, file_path) orelse return self;
    defer allocator.free(bytes);
    const parsed = std.json.parseFromSlice(File, allocator, bytes, .{ .ignore_unknown_fields = true }) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => {
            log.warn("{s} is not a list of projects ({t}); starting afresh", .{ file_path, err });
            return self;
        },
    };
    defer parsed.deinit();
    try self.projects.fill(allocator, parsed.value.recent_projects);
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

    var loaded = try load(allocator, std.testing.io, try allocator.dupeSentinel(u8, path, 0));
    defer loaded.deinit(allocator);
    try std.testing.expectEqual(@as(usize, 2), loaded.projects.paths.items.len);
    try std.testing.expectEqualStrings("/games/b", loaded.projects.paths.items[0]);
    try std.testing.expectEqualStrings("/games/a", loaded.projects.paths.items[1]);
}

test "projects that cannot be read for want of memory are an error, never a list of none" {
    // Each allocation of the read made to fail in turn. Read as an empty list, the next project
    // opened would be written over every other.
    const allocator = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try std.fs.path.joinZ(allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path, "projects.json" });
    var recent: RecentProjects = .{ .path = path };
    defer recent.deinit(allocator);
    for ([_][]const u8{ "/games/a", "/games/b" }) |project| recent.remember(allocator, std.testing.io, project);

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
        try std.testing.expectEqual(@as(usize, 2), loaded.projects.paths.items.len);
        break;
    }
}

//! A most-recent-first list of paths, as File → Recent and Recent projects keep them: first, once, the
//! oldest dropped past `kept` — the one rule for both. Each path is owned.

const std = @import("std");

const Recent = @This();

/// How many are kept.
kept: usize,
/// Most recent first.
paths: std.ArrayList([:0]u8) = .empty,

pub fn deinit(self: *Recent, allocator: std.mem.Allocator) void {
    self.clear(allocator);
    self.paths.deinit(allocator);
}

pub fn clear(self: *Recent, allocator: std.mem.Allocator) void {
    for (self.paths.items) |path| allocator.free(path);
    self.paths.clearRetainingCapacity();
}

/// `paths`, most recent first, as a file listed them: copied, the first `kept` of them.
pub fn fill(self: *Recent, allocator: std.mem.Allocator, paths: []const []const u8) std.mem.Allocator.Error!void {
    for (paths[0..@min(paths.len, self.kept)]) |path| {
        const owned = try allocator.dupeSentinel(u8, path, 0);
        errdefer allocator.free(owned);
        try self.paths.append(allocator, owned);
    }
}

/// `path` used: first, once, the oldest dropped past `kept`.
pub fn remember(self: *Recent, allocator: std.mem.Allocator, path: []const u8) std.mem.Allocator.Error!void {
    for (self.paths.items, 0..) |known, index| if (std.mem.eql(u8, known, path)) {
        const moved = self.paths.orderedRemove(index);
        try self.paths.insert(allocator, 0, moved);
        return;
    };
    const owned = try allocator.dupeSentinel(u8, path, 0);
    errdefer allocator.free(owned);
    try self.paths.insert(allocator, 0, owned);
    if (self.paths.items.len > self.kept) allocator.free(self.paths.pop().?);
}

/// The paths as a file lists them.
pub fn listed(self: *const Recent) []const []const u8 {
    return @ptrCast(self.paths.items);
}

test "a path used again goes first, once, and the oldest goes past what is kept" {
    const allocator = std.testing.allocator;
    var recent: Recent = .{ .kept = 3 };
    defer recent.deinit(allocator);
    for ([_][]const u8{ "/a", "/b", "/c", "/d" }) |path| try recent.remember(allocator, path);
    try std.testing.expectEqual(@as(usize, 3), recent.paths.items.len);
    try recent.remember(allocator, "/c");
    // Moved, not added again, and nothing else dropped for it.
    for ([_][]const u8{ "/c", "/d", "/b" }, recent.listed()) |expected, path| try std.testing.expectEqualStrings(expected, path);
}

test "a file's list is kept to the first that are kept" {
    const allocator = std.testing.allocator;
    var recent: Recent = .{ .kept = 2 };
    defer recent.deinit(allocator);
    try recent.fill(allocator, &.{ "/a", "/b", "/c" });
    try std.testing.expectEqual(@as(usize, 2), recent.paths.items.len);
    try std.testing.expectEqualStrings("/b", recent.paths.items[1]);
}

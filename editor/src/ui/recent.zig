//! A most-recent-first list of paths, as File → Recent and Recent projects keep them: the one rule for
//! both.

const std = @import("std");

/// `item` used: first in `list`, once, the oldest dropped past `kept`. The list owns its items.
pub fn remember(allocator: std.mem.Allocator, list: *std.ArrayList([:0]u8), item: []const u8, kept: usize) !void {
    for (list.items, 0..) |known, index| if (std.mem.eql(u8, known, item)) {
        const moved = list.orderedRemove(index);
        try list.insert(allocator, 0, moved);
        return;
    };
    const owned = try allocator.dupeSentinel(u8, item, 0);
    errdefer allocator.free(owned);
    try list.insert(allocator, 0, owned);
    if (list.items.len > kept) allocator.free(list.pop().?);
}

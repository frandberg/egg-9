//! What the editor last did: the status bar's message, and a line in the log, so the history is there
//! to scroll back through. Every part of the editor that reports holds a pointer to the one the
//! application owns.

const std = @import("std");
const engine = @import("egg-9");

const log = std.log.scoped(.editor);

const Status = @This();

message: engine.utils.BoundedString(capacity) = .{},

/// The longest message kept, in bytes: a longer one is cut.
pub const capacity = 160;

pub fn set(self: *Status, comptime format: []const u8, args: anytype) void {
    var buffer: [capacity]u8 = undefined;
    const text = std.fmt.bufPrint(&buffer, format, args) catch buffer[0..];
    self.message.set(text) catch {};
    log.info("{s}", .{text});
}

/// The noun for `count` of something: `one` for exactly one, else `many` — "1 entity", "3 entities",
/// in the status line and wherever the editor counts in a sentence.
pub fn pluralize(count: usize, one: [:0]const u8, many: [:0]const u8) [:0]const u8 {
    return if (count == 1) one else many;
}

test "a count of one takes the singular, any other the plural" {
    try std.testing.expectEqualStrings("entity", pluralize(1, "entity", "entities"));
    try std.testing.expectEqualStrings("entities", pluralize(0, "entity", "entities"));
    try std.testing.expectEqualStrings("entities", pluralize(2, "entity", "entities"));
}

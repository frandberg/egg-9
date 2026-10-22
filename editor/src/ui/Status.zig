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

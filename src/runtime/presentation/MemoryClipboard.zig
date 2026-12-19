//! The clipboard the runtime hands its app when it runs with no window system: text kept in memory, the
//! app's own for the run. There is no system clipboard to own without a window system on some
//! platforms, and an automated run writing to the user's would be a side effect nobody asked for.

const std = @import("std");
const core = @import("core");

const Clipboard = core.WindowSystem.Clipboard;
const log = std.log.scoped(.runtime);

const MemoryClipboard = @This();

allocator: std.mem.Allocator,
/// What was last set, owned; `null` until something is.
held: ?[:0]u8 = null,

pub fn init(allocator: std.mem.Allocator) MemoryClipboard {
    return .{ .allocator = allocator };
}

pub fn deinit(self: *MemoryClipboard) void {
    if (self.held) |held| self.allocator.free(held);
    self.held = null;
}

/// This as the clipboard an app is handed. It must stay where it is while the clipboard is used.
pub fn clipboard(self: *MemoryClipboard) Clipboard {
    return .{ .ctx = self, .vtab = &vtab };
}

const vtab: Clipboard.VTab = .{ .text = &text, .set_text = &setText };

fn from(ctx: *anyopaque) *MemoryClipboard {
    return @ptrCast(@alignCast(ctx));
}

fn text(ctx: *anyopaque) ?[:0]const u8 {
    return from(ctx).held;
}

/// Out of memory, the clipboard keeps what it held: the signature has no error to carry, and an empty
/// clipboard would lose what was there for nothing.
fn setText(ctx: *anyopaque, value: [:0]const u8) void {
    const self = from(ctx);
    const copy = self.allocator.dupeSentinel(u8, value, 0) catch {
        log.warn("the clipboard's text not set: out of memory", .{});
        return;
    };
    if (self.held) |held| self.allocator.free(held);
    self.held = copy;
}

test "the clipboard holds nothing until set, then the text last set, its own copy" {
    var memory: MemoryClipboard = .init(std.testing.allocator);
    defer memory.deinit();
    const board = memory.clipboard();
    try std.testing.expectEqual(null, board.text());

    var first = "first".*;
    board.setText(&first);
    // The caller's buffer is its own: written over, the clipboard is not.
    first[0] = 'X';
    try std.testing.expectEqualStrings("first", board.text().?);
    board.setText("second");
    try std.testing.expectEqualStrings("second", board.text().?);
}

test "out of memory, setting the clipboard leaves what it held" {
    var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = 1 });
    var memory: MemoryClipboard = .init(failing.allocator());
    defer memory.deinit();
    const board = memory.clipboard();
    board.setText("kept");

    const log_level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = log_level;
    board.setText("lost");
    try std.testing.expectEqualStrings("kept", board.text().?);
}

const std = @import("std");
const Gfx = @import("../graphics/Graphics.zig");
const window = @import("window.zig");
const event = @import("event.zig");
const input = @import("input.zig");

const Event = event.Event;

const Context = @This();

ctx: *anyopaque,
vtab: *const VTab,

pub fn createWindow(self: Context, spec: window.Spec) !window.Handle {
    const handle = window.Handle.next();
    try self.vtab.create_window(self.ctx, handle, spec);
    return handle;
}

pub fn destroyWindow(self: Context, handle: window.Handle) void {
    self.vtab.destroy_window(self.ctx, handle);
}

/// Show, hide, or capture the cursor for a window.
///
/// Lives here rather than on `Input` because it acts on the window system, not on accumulated
/// state — but `Input.setCursorMode` forwards to it so callers have one place to look.
pub fn setCursorMode(self: Context, handle: window.Handle, mode: input.CursorMode) !void {
    try self.vtab.set_cursor_mode(self.ctx, handle, mode);
}

pub const VTab = struct {
    create_window: *const fn (*anyopaque, window.Handle, window.Spec) anyerror!void,
    destroy_window: *const fn (*anyopaque, window.Handle) void,
    set_cursor_mode: *const fn (*anyopaque, window.Handle, input.CursorMode) anyerror!void,
};

const std = @import("std");
const Gfx = @import("../graphics/Graphics.zig");
const window = @import("window.zig");
const event = @import("event.zig");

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

pub const VTab = struct {
    create_window: *const fn (*anyopaque, window.Handle, window.Spec) anyerror!void,
    destroy_window: *const fn (*anyopaque, window.Handle) void,
};

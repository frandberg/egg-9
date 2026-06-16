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

pub fn windowSurfaceProvider(self: Context, handle: window.Handle) ?Gfx.wsi.SurfaceProvider {
    return self.vtab.window_surface_provider(self.ctx, handle);
}

pub fn pollEvents(self: Context, allocator: std.mem.Allocator) []const Event {
    return self.vtab.poll_events(self.ctx, allocator);
}

pub const VTab = struct {
    create_window: *const fn (*anyopaque, window.Handle, window.Spec) anyerror!void,
    destroy_window: *const fn (*anyopaque, window.Handle) void,

    window_surface_provider: *const fn (*anyopaque, window.Handle) ?Gfx.wsi.SurfaceProvider,

    poll_events: *const fn (*anyopaque, std.mem.Allocator) []const Event,
};

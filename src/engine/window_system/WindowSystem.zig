const std = @import("std");
const Gfx = @import("../graphics/Graphics.zig");
const utils = @import("utils");
const event = @import("event.zig");

pub const Context = @import("Context.zig");
pub const window = @import("window.zig");
pub const Event = event.Event;

pub const WindowHandle = window.Handle;
pub const WindowSpec = window.Spec;

const SurfaceHandle = Gfx.wsi.SurfaceHandle;

const log = std.log.scoped(.window_system);

const WindowSystem = @This();

const WindowSurfaceMap = std.array_hash_map.Auto(WindowHandle, SurfaceHandle);

ws_ctx: Context,
gfx_ctx: Gfx.Context,

allocator: std.mem.Allocator,
window_to_surface: WindowSurfaceMap = .empty,

pub fn init(allocator: std.mem.Allocator, ws_ctx: Context, gfx_ctx: Gfx.Context) WindowSystem {
    return .{
        .allocator = allocator,
        .ws_ctx = ws_ctx,
        .gfx_ctx = gfx_ctx,
    };
}

pub fn deinit(self: *WindowSystem) void {
    while (self.window_to_surface.count() != 0) {
        const window_handle = self.window_to_surface.keys()[0];
        self.destroyWindow(window_handle);
    }
    self.window_to_surface.deinit(self.allocator);
}

pub fn pollEvents(self: *WindowSystem, allocator: std.mem.Allocator) []const Event {
    return self.ws_ctx.pollEvents(allocator);
}

pub fn createWindow(self: *WindowSystem, spec: WindowSpec) !WindowHandle {
    const window_handle = try self.ws_ctx.createWindow(spec);
    errdefer self.ws_ctx.destroyWindow(window_handle);

    const surface_provider = self.ws_ctx.windowSurfaceProvider(window_handle) orelse return error.NoSurfaceProvider;

    const surface_handle = try self.gfx_ctx.createSurface(surface_provider);
    errdefer self.gfx_ctx.destroySurface(surface_handle);

    try self.window_to_surface.put(self.allocator, window_handle, surface_handle);
    return window_handle;
}

pub fn destroyWindow(self: *WindowSystem, window_handle: WindowHandle) void {
    if (self.window_to_surface.fetchSwapRemove(window_handle)) |kv| {
        const surface_handle = kv.value;

        self.gfx_ctx.destroySurface(surface_handle);
        self.ws_ctx.destroyWindow(window_handle);
    } else {
        log.warn("Tried to destroy non-existent window {f}", .{window_handle});
    }
}

pub fn windowSurface(self: *const WindowSystem, handle: WindowHandle) ?SurfaceHandle {
    return self.window_to_surface.get(handle);
}

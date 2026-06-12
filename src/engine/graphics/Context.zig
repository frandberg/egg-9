const std = @import("std");
const wsi = @import("window_system_integration.zig");

const ApiId = @import("ApiId.zig");

const Context = @This();

ctx: *anyopaque,
vtab: *const VTab,

pub fn createSurface(self: Context, provider: wsi.SurfaceProvider) !wsi.SurfaceHandle {
    const surface_handle = wsi.SurfaceHandle.next();
    try provider.createSurface(self, surface_handle);
    return surface_handle;
}

pub fn destroySurface(self: Context, surface_handle: wsi.SurfaceHandle) void {
    self.vtab.destroySurface(self.ctx, surface_handle);
}

pub fn api(self: Context) ApiId {
    return self.vtab.api();
}

pub const VTab = struct {
    api: *const fn () ApiId,
    destroy_surface: *const fn (ctx: *anyopaque, surface_handle: wsi.SurfaceHandle) void,
};

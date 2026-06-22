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

pub fn beginFrame(self: Context) void {
    self.vtab.beginFrame(self.ctx);
}

pub fn endFrame(self: Context) void {
    self.vtab.endFrame(self.ctx);
}

pub const VTab = struct {
    api: *const fn () ApiId,
    destroySurface: *const fn (*anyopaque, wsi.SurfaceHandle) void,
    beginFrame: *const fn (*anyopaque) void,
    endFrame: *const fn (*anyopaque) void,
};

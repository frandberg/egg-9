const std = @import("std");
const math = @import("math");
const wsi = @import("window_system_integration.zig");
const render_pass = @import("render_pass.zig");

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

pub fn beginFrame(self: Context) !void {
    try self.vtab.beginFrame(self.ctx);
}

pub fn endFrame(self: Context) !void {
    try self.vtab.endFrame(self.ctx);
}

pub fn waitIdle(self: Context) !void {
    try self.vtab.waitIdle(self.ctx);
}

pub fn surfaceSize(self: Context, surface_handle: wsi.SurfaceHandle) !math.Size2Du {
    return try self.vtab.surfaceSize(self.ctx, surface_handle);
}

pub fn resizeSurface(self: Context, surface_handle: wsi.SurfaceHandle, size: math.Size2Du) !void {
    try self.vtab.resizeSurface(self.ctx, surface_handle, size);
}

pub fn beginRenderPass(self: Context, desc: render_pass.Desc) anyerror!?render_pass.RenderPass {
    return try self.vtab.beginRenderPass(self.ctx, desc);
}

pub const VTab = struct {
    api: *const fn () ApiId,
    destroySurface: *const fn (*anyopaque, wsi.SurfaceHandle) void,
    beginFrame: *const fn (*anyopaque) anyerror!void,
    endFrame: *const fn (*anyopaque) anyerror!void,
    waitIdle: *const fn (*anyopaque) anyerror!void,
    surfaceSize: *const fn (*anyopaque, wsi.SurfaceHandle) anyerror!math.Size2Du,
    resizeSurface: *const fn (*anyopaque, wsi.SurfaceHandle, math.Size2Du) anyerror!void,
    beginRenderPass: *const fn (*anyopaque, render_pass.Desc) anyerror!?render_pass.RenderPass,
};

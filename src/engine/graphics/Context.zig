const std = @import("std");
const math = @import("math");
const wsi = @import("window_system_integration.zig");
const RenderPass = @import("RenderPass.zig");
const Buffer = @import("Buffer.zig");
const Pipeline = @import("Pipeline.zig");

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

pub fn beginRenderPass(self: Context, desc: RenderPass.Desc) anyerror!?RenderPass {
    return try self.vtab.beginRenderPass(self.ctx, desc);
}

pub fn createStaticBuffer(self: Context, usage: Buffer.Binding, size: usize, reader: *std.Io.Reader) !Buffer.Handle {
    const buffer_handle = Buffer.Handle.next();
    try self.vtab.createStaticBuffer(self.ctx, buffer_handle, usage, size, reader);
    return buffer_handle;
}

pub fn createDynamicBuffer(self: Context, size: usize, usage: Buffer.Binding) !Buffer.Handle {
    const buffer_handle = Buffer.Handle.next();
    try self.vtab.createDynamicBuffer(self.ctx, buffer_handle, size, usage);
    return buffer_handle;
}

pub fn uploadBuffer(self: Context, buffer_handle: Buffer.Handle, offset: u64, size: usize, reader: *std.Io.Reader) !void {
    try self.vtab.uploadBuffer(self.ctx, buffer_handle, offset, size, reader);
}

pub fn destroyBuffer(self: Context, buffer_handle: Buffer.Handle) void {
    self.vtab.destroyBuffer(self.ctx, buffer_handle);
}

pub fn createGraphicsPipeline(self: Context, desc: Pipeline.GraphicsDesc) !Pipeline.Handle {
    const handle = Pipeline.Handle.next();
    try self.vtab.createGraphicsPipeline(self.ctx, handle, desc);
    return handle;
}

pub fn destroyPipeline(self: Context, pipeline_handle: Pipeline.Handle) void {
    self.vtab.destroyPipeline(self.ctx, pipeline_handle);
}

pub const VTab = struct {
    api: *const fn () ApiId,
    destroySurface: *const fn (*anyopaque, wsi.SurfaceHandle) void,
    beginFrame: *const fn (*anyopaque) anyerror!void,
    endFrame: *const fn (*anyopaque) anyerror!void,
    waitIdle: *const fn (*anyopaque) anyerror!void,
    surfaceSize: *const fn (*anyopaque, wsi.SurfaceHandle) anyerror!math.Size2Du,
    resizeSurface: *const fn (*anyopaque, wsi.SurfaceHandle, math.Size2Du) anyerror!void,
    beginRenderPass: *const fn (*anyopaque, RenderPass.Desc) anyerror!?RenderPass,
    createStaticBuffer: *const fn (*anyopaque, Buffer.Handle, Buffer.Binding, usize, *std.Io.Reader) anyerror!void,
    createDynamicBuffer: *const fn (*anyopaque, Buffer.Handle, usize, Buffer.Binding) anyerror!void,
    uploadBuffer: *const fn (*anyopaque, Buffer.Handle, u64, usize, *std.Io.Reader) anyerror!void,
    destroyBuffer: *const fn (*anyopaque, Buffer.Handle) void,
    createGraphicsPipeline: *const fn (*anyopaque, Pipeline.Handle, Pipeline.GraphicsDesc) anyerror!void,
    destroyPipeline: *const fn (*anyopaque, Pipeline.Handle) void,
};

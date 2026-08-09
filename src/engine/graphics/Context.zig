const std = @import("std");
const math = @import("math");
const Surface = @import("Surface.zig");
const Buffer = @import("Buffer.zig");
const Pipeline = @import("Pipeline.zig");
const Texture = @import("Texture.zig");
const Sampler = @import("Sampler.zig");
const ShaderData = @import("ShaderData.zig");

const Context = @This();

ctx: *anyopaque,
vtab: *const VTab,

pub fn destroySurface(self: Context, surface_handle: Surface.Handle) void {
    self.vtab.destroySurface(self.ctx, surface_handle);
}

pub fn surfaceSize(self: Context, surface_handle: Surface.Handle) !math.Size2Du {
    return try self.vtab.surfaceSize(self.ctx, surface_handle);
}

pub fn resizeSurface(self: Context, surface_handle: Surface.Handle, size: math.Size2Du) !void {
    try self.vtab.resizeSurface(self.ctx, surface_handle, size);
}

pub fn createStaticBuffer(self: Context, usage: Buffer.Binding, size: usize) !Buffer.Handle {
    const buffer_handle = Buffer.Handle.next();
    try self.vtab.createStaticBuffer(self.ctx, buffer_handle, usage, size);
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

pub fn createTexture(self: Context, desc: Texture.Desc) !Texture.Handle {
    const texture_handle = Texture.Handle.next();
    try self.vtab.createTexture(self.ctx, texture_handle, desc);
    return texture_handle;
}

pub fn uploadTexture(self: Context, texture_handle: Texture.Handle, desc: Texture.UploadDesc, reader: *std.Io.Reader) !void {
    try self.vtab.uploadTexture(self.ctx, texture_handle, desc, reader);
}

pub fn destroyTexture(self: Context, texture_handle: Texture.Handle) void {
    self.vtab.destroyTexture(self.ctx, texture_handle);
}

pub fn createSampler(self: Context, desc: Sampler.Desc) !Sampler.Handle {
    const sampler_handle = Sampler.Handle.next();
    try self.vtab.createSampler(self.ctx, sampler_handle, desc);
    return sampler_handle;
}

pub fn destroySampler(self: Context, sampler_handle: Sampler.Handle) void {
    self.vtab.destroySampler(self.ctx, sampler_handle);
}

pub fn createShaderDataLayout(self: Context, desc: ShaderData.LayoutDesc) !ShaderData.LayoutHandle {
    const layout_handle = ShaderData.LayoutHandle.next();
    try self.vtab.createShaderDataLayout(self.ctx, layout_handle, desc);
    return layout_handle;
}

pub fn destroyShaderDataLayout(self: Context, layout_handle: ShaderData.LayoutHandle) void {
    self.vtab.destroyShaderDataLayout(self.ctx, layout_handle);
}

pub fn createShaderDataSet(self: Context, layout_handle: ShaderData.LayoutHandle) !ShaderData.SetHandle {
    const set_handle = ShaderData.SetHandle.next();
    try self.vtab.createShaderDataSet(self.ctx, set_handle, layout_handle);
    return set_handle;
}

pub fn writeShaderData(self: Context, set_handle: ShaderData.SetHandle, writes: []const ShaderData.Write) !void {
    try self.vtab.writeShaderData(self.ctx, set_handle, writes);
}

pub fn destroyShaderDataSet(self: Context, set_handle: ShaderData.SetHandle) void {
    self.vtab.destroyShaderDataSet(self.ctx, set_handle);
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
    destroySurface: *const fn (*anyopaque, Surface.Handle) void,
    surfaceSize: *const fn (*anyopaque, Surface.Handle) anyerror!math.Size2Du,
    resizeSurface: *const fn (*anyopaque, Surface.Handle, math.Size2Du) anyerror!void,
    createStaticBuffer: *const fn (*anyopaque, Buffer.Handle, Buffer.Binding, usize) anyerror!void,
    createDynamicBuffer: *const fn (*anyopaque, Buffer.Handle, usize, Buffer.Binding) anyerror!void,
    uploadBuffer: *const fn (*anyopaque, Buffer.Handle, u64, usize, *std.Io.Reader) anyerror!void,
    destroyBuffer: *const fn (*anyopaque, Buffer.Handle) void,
    createTexture: *const fn (*anyopaque, Texture.Handle, Texture.Desc) anyerror!void,
    uploadTexture: *const fn (*anyopaque, Texture.Handle, Texture.UploadDesc, *std.Io.Reader) anyerror!void,
    destroyTexture: *const fn (*anyopaque, Texture.Handle) void,
    createSampler: *const fn (*anyopaque, Sampler.Handle, Sampler.Desc) anyerror!void,
    destroySampler: *const fn (*anyopaque, Sampler.Handle) void,
    createShaderDataLayout: *const fn (*anyopaque, ShaderData.LayoutHandle, ShaderData.LayoutDesc) anyerror!void,
    destroyShaderDataLayout: *const fn (*anyopaque, ShaderData.LayoutHandle) void,
    createShaderDataSet: *const fn (*anyopaque, ShaderData.SetHandle, ShaderData.LayoutHandle) anyerror!void,
    writeShaderData: *const fn (*anyopaque, ShaderData.SetHandle, []const ShaderData.Write) anyerror!void,
    destroyShaderDataSet: *const fn (*anyopaque, ShaderData.SetHandle) void,
    createGraphicsPipeline: *const fn (*anyopaque, Pipeline.Handle, Pipeline.GraphicsDesc) anyerror!void,
    destroyPipeline: *const fn (*anyopaque, Pipeline.Handle) void,
};

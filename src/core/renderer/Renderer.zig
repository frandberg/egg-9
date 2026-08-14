const math = @import("math");
const Gfx = @import("../graphics/Graphics.zig");

const Buffer = Gfx.Buffer;
const Pipeline = Gfx.Pipeline;
const PipelineLayout = Gfx.PipelineLayout;
const ShaderData = Gfx.ShaderData;
const render_target = @import("render_target.zig");

pub const RenderPass = @import("RenderPass.zig");

pub const RenderTarget = render_target.RenderTarget;

const Renderer = @This();

ctx: *anyopaque,
vtab: *const VTab,

pub fn beginRenderPass(self: Renderer, desc: RenderPass.Desc) !void {
    try self.vtab.beginRenderPass(self.ctx, desc);
}

pub fn endRenderPass(self: Renderer) void {
    self.vtab.endRenderPass(self.ctx);
}

pub fn bindPipeline(self: Renderer, pipeline: Pipeline.Handle) !void {
    try self.vtab.bindPipeline(self.ctx, pipeline);
}

pub fn bindVertexBuffer(self: Renderer, buffer: Buffer.Handle, offset: u64) !void {
    try self.vtab.bindVertexBuffer(self.ctx, buffer, offset);
}

pub fn bindIndexBuffer(self: Renderer, buffer: Buffer.Handle, offset: u64, index_type: IndexType) !void {
    try self.vtab.bindIndexBuffer(self.ctx, buffer, offset, index_type);
}

pub fn bindShaderData(self: Renderer, layout: PipelineLayout.Handle, slot: u32, set: ShaderData.SetHandle) !void {
    try self.vtab.bindShaderData(self.ctx, layout, slot, set);
}

pub fn allocateTransientShaderDataSet(self: Renderer, pool: ShaderData.SetPoolHandle, layout: ShaderData.LayoutHandle) !?ShaderData.SetHandle {
    const set_handle = ShaderData.SetHandle.next();
    if (!try self.vtab.allocateTransientShaderDataSet(self.ctx, set_handle, pool, layout)) return null;
    return set_handle;
}

pub fn writeShaderData(self: Renderer, set: ShaderData.SetHandle, writes: []const ShaderData.Write) !void {
    try self.vtab.writeShaderData(self.ctx, set, writes);
}

pub fn setShaderConstants(self: Renderer, layout: PipelineLayout.Handle, offset: u32, bytes: []const u8) !void {
    try self.vtab.setShaderConstants(self.ctx, layout, offset, bytes);
}

pub fn draw(self: Renderer, vertex_count: u32, instance_count: u32, first_vertex: u32, first_instance: u32) !void {
    try self.vtab.draw(self.ctx, vertex_count, instance_count, first_vertex, first_instance);
}

pub fn drawIndexed(self: Renderer, index_count: u32, instance_count: u32, first_index: u32, vertex_offset: i32, first_instance: u32) !void {
    try self.vtab.drawIndexed(self.ctx, index_count, instance_count, first_index, vertex_offset, first_instance);
}

pub const VTab = struct {
    beginRenderPass: *const fn (*anyopaque, RenderPass.Desc) anyerror!void,
    endRenderPass: *const fn (*anyopaque) void,
    bindPipeline: *const fn (*anyopaque, Pipeline.Handle) anyerror!void,
    bindVertexBuffer: *const fn (*anyopaque, Buffer.Handle, u64) anyerror!void,
    bindIndexBuffer: *const fn (*anyopaque, Buffer.Handle, u64, IndexType) anyerror!void,
    bindShaderData: *const fn (*anyopaque, PipelineLayout.Handle, u32, ShaderData.SetHandle) anyerror!void,
    allocateTransientShaderDataSet: *const fn (*anyopaque, ShaderData.SetHandle, ShaderData.SetPoolHandle, ShaderData.LayoutHandle) anyerror!bool,
    writeShaderData: *const fn (*anyopaque, ShaderData.SetHandle, []const ShaderData.Write) anyerror!void,
    setShaderConstants: *const fn (*anyopaque, PipelineLayout.Handle, u32, []const u8) anyerror!void,
    draw: *const fn (*anyopaque, u32, u32, u32, u32) anyerror!void,
    drawIndexed: *const fn (*anyopaque, u32, u32, u32, i32, u32) anyerror!void,
};

pub const IndexType = enum {
    u16,
    u32,
};

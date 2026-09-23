const Gfx = @import("../graphics/Graphics.zig");

const Buffer = Gfx.Buffer;
const Pipeline = Gfx.Pipeline;
const PipelineLayout = Gfx.PipelineLayout;
const ShaderData = Gfx.ShaderData;
const RenderPass = @import("RenderPass.zig");

const CommandBuffer = @This();

ctx: *anyopaque,
vtab: *const VTab,

pub fn beginRenderPass(self: CommandBuffer, desc: RenderPass.Desc) !void {
    try self.vtab.beginRenderPass(self.ctx, desc);
}

pub fn endRenderPass(self: CommandBuffer) void {
    self.vtab.endRenderPass(self.ctx);
}

pub fn bindPipeline(self: CommandBuffer, pipeline: Pipeline.Handle) !void {
    try self.vtab.bindPipeline(self.ctx, pipeline);
}

pub fn bindVertexBuffer(self: CommandBuffer, buffer: Buffer.Handle, offset: u64) !void {
    try self.vtab.bindVertexBuffer(self.ctx, buffer, offset);
}

pub fn bindIndexBuffer(self: CommandBuffer, buffer: Buffer.Handle, offset: u64, index_type: IndexType) !void {
    try self.vtab.bindIndexBuffer(self.ctx, buffer, offset, index_type);
}

pub fn bindShaderData(self: CommandBuffer, layout: PipelineLayout.Handle, slot: u32, set: ShaderData.SetHandle) !void {
    try self.vtab.bindShaderData(self.ctx, layout, slot, set);
}

/// Allocate a shader data set that lives until the end of this frame.
///
/// `pool` must have been created with `.transient` usage. The set is recycled for you when the
/// frame's slot comes back around — do not free it, and do not hold it past this frame.
pub fn allocateTransientShaderDataSet(self: CommandBuffer, pool: ShaderData.SetPoolHandle, layout: ShaderData.LayoutHandle) !?ShaderData.SetHandle {
    const set_handle = ShaderData.SetHandle.next();
    if (!try self.vtab.allocateTransientShaderDataSet(self.ctx, set_handle, pool, layout)) return null;
    return set_handle;
}

/// Write shader data for a set used by this frame.
///
/// Unlike `Context.writeShaderData`, this knows which frame is recording, so it can resolve an
/// offscreen target to that frame's image. Writes naming a target must come through here.
pub fn writeShaderData(self: CommandBuffer, set: ShaderData.SetHandle, writes: []const ShaderData.Write) !void {
    try self.vtab.writeShaderData(self.ctx, set, writes);
}

/// Begin writing a dynamic buffer for this frame.
///
/// Lives here rather than on `Context` for the same reason `writeShaderData` does: a dynamic buffer
/// is one allocation per frame slot, and only the recorder knows which slot is recording. Writing
/// one through `Context` would land in a slot an earlier frame may still be reading, which is the
/// race this exists to prevent — so `Context` rejects it.
///
/// Static buffers go the other way: they are written through `Context.uploadBufferSlice`, on the
/// transfer queue, deliberately not tied to a frame at all.
pub fn beginBufferWrite(self: CommandBuffer, buffer: Buffer.Handle, offset: u64, size: usize) !Buffer.WriteDesc {
    return try self.vtab.beginBufferWrite(self.ctx, buffer, offset, size);
}

pub fn endBufferWrite(self: CommandBuffer, write: Buffer.WriteDesc) !void {
    try self.vtab.endBufferWrite(self.ctx, write);
}

pub fn cancelBufferWrite(self: CommandBuffer, write: Buffer.WriteDesc) void {
    self.vtab.cancelBufferWrite(self.ctx, write);
}

pub fn setShaderConstants(self: CommandBuffer, layout: PipelineLayout.Handle, offset: u32, bytes: []const u8) !void {
    try self.vtab.setShaderConstants(self.ctx, layout, offset, bytes);
}

pub fn draw(self: CommandBuffer, vertex_count: u32, instance_count: u32, first_vertex: u32, first_instance: u32) !void {
    try self.vtab.draw(self.ctx, vertex_count, instance_count, first_vertex, first_instance);
}

pub fn drawIndexed(self: CommandBuffer, index_count: u32, instance_count: u32, first_index: u32, vertex_offset: i32, first_instance: u32) !void {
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
    beginBufferWrite: *const fn (*anyopaque, Buffer.Handle, u64, usize) anyerror!Buffer.WriteDesc,
    endBufferWrite: *const fn (*anyopaque, Buffer.WriteDesc) anyerror!void,
    cancelBufferWrite: *const fn (*anyopaque, Buffer.WriteDesc) void,
    setShaderConstants: *const fn (*anyopaque, PipelineLayout.Handle, u32, []const u8) anyerror!void,
    draw: *const fn (*anyopaque, u32, u32, u32, u32) anyerror!void,
    drawIndexed: *const fn (*anyopaque, u32, u32, u32, i32, u32) anyerror!void,
};

pub const IndexType = enum {
    u16,
    u32,
};

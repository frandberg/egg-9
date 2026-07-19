const math = @import("math");

const Buffer = @import("Buffer.zig");
const Pipeline = @import("Pipeline.zig");
const render_target = @import("render_target.zig");

pub const RenderTarget = render_target.RenderTarget;

const RenderPass = @This();

ctx: *anyopaque,
vtab: *const VTab,

pub fn setViewport(self: RenderPass, viewport: math.Viewport) void {
    self.vtab.setViewport(self.ctx, viewport);
}

pub fn setScissor(self: RenderPass, scissor: math.Recti) void {
    self.vtab.setScissor(self.ctx, scissor);
}

pub fn bindPipeline(self: RenderPass, pipeline: Pipeline.Handle) void {
    self.vtab.bindPipeline(self.ctx, pipeline);
}

pub fn bindVertexBuffer(self: RenderPass, buffer: Buffer.Handle, offset: u64) void {
    self.vtab.bindVertexBuffer(self.ctx, buffer, offset);
}

pub fn bindIndexBuffer(self: RenderPass, buffer: Buffer.Handle, offset: u64, index_type: IndexType) void {
    self.vtab.bindIndexBuffer(self.ctx, buffer, offset, index_type);
}

pub fn draw(self: RenderPass, vertex_count: u32, instance_count: u32, first_vertex: u32, first_instance: u32) void {
    self.vtab.draw(self.ctx, vertex_count, instance_count, first_vertex, first_instance);
}

pub fn drawIndexed(self: RenderPass, index_count: u32, instance_count: u32, first_index: u32, vertex_offset: i32, first_instance: u32) void {
    self.vtab.drawIndexed(self.ctx, index_count, instance_count, first_index, vertex_offset, first_instance);
}

pub fn end(self: RenderPass) void {
    self.vtab.end(self.ctx);
}

pub const VTab = struct {
    setViewport: *const fn (*anyopaque, math.Viewport) void,
    setScissor: *const fn (*anyopaque, math.Recti) void,
    bindPipeline: *const fn (*anyopaque, Pipeline.Handle) void,
    bindVertexBuffer: *const fn (*anyopaque, Buffer.Handle, u64) void,
    bindIndexBuffer: *const fn (*anyopaque, Buffer.Handle, u64, IndexType) void,
    draw: *const fn (*anyopaque, u32, u32, u32, u32) void,
    drawIndexed: *const fn (*anyopaque, u32, u32, u32, i32, u32) void,
    end: *const fn (*anyopaque) void,
};

pub const IndexType = enum {
    u16,
    u32,
};

pub const ClearValue = union(enum) {
    none,
    color: [4]f32,
    depth_stencil: struct {
        depth: f32,
        stencil: u32,
    },
};

pub const Usage = enum {
    color,
    depth,
    stencil,
    depth_stencil,
};

pub const Attachment = struct {
    target: RenderTarget,
    usage: Usage,
    clear_value: ClearValue = .none,
};

pub const Desc = struct {
    attachments: []const Attachment,
    viewport: ?math.Viewport = null,
    size: math.Size2Du,
};

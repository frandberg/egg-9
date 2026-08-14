const std = @import("std");
const engine_core = @import("core");
const utils = @import("utils");

const Core = @import("../Core.zig");
const RenderPass = @import("RenderPass.zig");
const FrameContext = @import("FrameContext.zig");
const ResourceManager = @import("../Resources/Manager.zig");
const PresentContext = @import("../PresentContext.zig");
const Queue = @import("../Queue.zig");
const common = @import("../common.zig");

const Gfx = engine_core.Graphics;
const Renderer = engine_core.Renderer;
const max_frames_in_flight = common.max_frames_in_flight;
const assert = utils.assert;
const RenderContext = @This();

core_handles: Core.Handles,
frame_ctxs: [max_frames_in_flight]FrameContext,
frame_ctx_idx: ?usize = null,
render_pass: ?RenderPass = null,
frame_index: usize = 0,

pub fn init(allocator: std.mem.Allocator, core_handles: Core.Handles) !RenderContext {
    var frames: [max_frames_in_flight]FrameContext = undefined;
    var initialized: usize = 0;
    errdefer {
        for (frames[0..initialized]) |*frame| {
            frame.deinit();
        }
    }

    for (&frames) |*frame| {
        frame.* = try .init(allocator, core_handles, core_handles.graphics_queue.family_index);
        initialized += 1;
    }
    return .{
        .core_handles = core_handles,
        .frame_ctxs = frames,
    };
}

pub fn deinit(self: *RenderContext) void {
    for (&self.frame_ctxs) |*frame| {
        frame.submission_tracker.cancel();
        frame.submission_tracker.waitAndReset(self.core_handles.device, std.math.maxInt(u64)) catch {};
        frame.deinit();
    }
}

pub fn begin(self: *RenderContext, resource_manager: *ResourceManager) !void {
    if (self.frame_ctx_idx != null) return error.FrameAlreadyActive;

    const frame_ctx_idx = self.frame_index % max_frames_in_flight;

    const frame_ctx = &self.frame_ctxs[frame_ctx_idx];

    try frame_ctx.submission_tracker.waitAndReset(self.core_handles.device, std.math.maxInt(u64));
    try resource_manager.resetTransientShaderDataSetPools(frame_ctx_idx);

    try frame_ctx.begin();

    self.frame_ctx_idx = frame_ctx_idx;
}

pub fn currentFrameContext(self: *RenderContext) ?*FrameContext {
    const frame_ctx_index = self.frame_ctx_idx orelse return null;
    return &self.frame_ctxs[frame_ctx_index];
}

pub fn end(self: *RenderContext) !void {
    const frame_context = self.currentFrameContext() orelse @panic("No active frame when ending");

    assert(self.render_pass == null, "Render pass still active", .{});
    try frame_context.end();
}

pub fn submit(self: *RenderContext, builder: *Queue.SubmissionBuilder) !void {
    const frame_context = self.currentFrameContext() orelse return error.NoActiveFrame;
    try frame_context.submit(builder);
    self.frame_index += 1;
    self.frame_ctx_idx = null;
}

pub fn cancelFrame(self: *RenderContext) void {
    if (self.currentFrameContext()) |frame| {
        frame.submission_tracker.cancel();
    }
    self.frame_ctx_idx = null;
}

pub fn beginRenderPass(self: *RenderContext, resource_manager: *ResourceManager, present_context: ?*PresentContext, desc: Renderer.RenderPass.Desc) !void {
    assert(self.render_pass == null, "Render pass already active", .{});
    const frame_ctx = self.currentFrameContext() orelse @panic("No active frame");
    self.render_pass = try RenderPass.begin(&self.core_handles, resource_manager, present_context, frame_ctx, self.frame_index, desc);
}

pub fn endRenderPass(self: *RenderContext) void {
    const render_pass = self.activeRenderPass();
    render_pass.end();
    self.render_pass = null;
}

pub fn bindPipeline(self: *RenderContext, pipeline_handle: Gfx.Pipeline.Handle) void {
    const render_pass = self.activeRenderPass();
    render_pass.bindPipeline(pipeline_handle);
}

pub fn bindVertexBuffer(self: *RenderContext, buffer_handle: Gfx.Buffer.Handle, offset: u64) void {
    const render_pass = self.activeRenderPass();
    render_pass.bindVertexBuffer(buffer_handle, offset);
}

pub fn bindIndexBuffer(self: *RenderContext, buffer_handle: Gfx.Buffer.Handle, offset: u64, index_type: Renderer.IndexType) void {
    const render_pass = self.activeRenderPass();
    render_pass.bindIndexBuffer(buffer_handle, offset, index_type);
}

pub fn bindShaderData(self: *RenderContext, layout_handle: Gfx.PipelineLayout.Handle, set_handle: Gfx.ShaderData.SetHandle, slot: u32) void {
    const render_pass = self.activeRenderPass();
    render_pass.bindShaderData(layout_handle, set_handle, slot);
}

pub fn setShaderConstants(self: *RenderContext, layout_handle: Gfx.PipelineLayout.Handle, offset: u32, bytes: []const u8) !void {
    const render_pass = self.activeRenderPass();
    try render_pass.setShaderConstants(layout_handle, offset, bytes);
}

pub fn draw(self: *RenderContext, vertex_count: u32, instance_count: u32, first_vertex: u32, first_instance: u32) void {
    const render_pass = self.activeRenderPass();
    render_pass.draw(vertex_count, instance_count, first_vertex, first_instance);
}

pub fn drawIndexed(self: *RenderContext, index_count: u32, instance_count: u32, first_index: u32, vertex_offset: i32, first_instance: u32) void {
    const render_pass = self.activeRenderPass();
    render_pass.drawIndexed(index_count, instance_count, first_index, vertex_offset, first_instance);
}

fn activeRenderPass(self: *RenderContext) *RenderPass {
    return if (self.render_pass) |*render_pass| render_pass else @panic("No active render pass");
}

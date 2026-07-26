const std = @import("std");
const vk = @import("vulkan");
const utils = @import("utils");
const math = @import("math");

const engine = @import("engine");
const Gfx = engine.Graphics;
const Renderer = engine.Renderer;

const Core = @import("Core.zig");
const Queue = @import("Queue.zig");
const RenderContext = @import("renderer/RenderContext.zig");
const ResourceManager = @import("Resources/Manager.zig");
const TransferContext = @import("TransferContext.zig");
const wsi = @import("window_system_integration.zig");

const default_staging_buffer_size = 16 * 1024 * 1024;
const assert = utils.assert;

pub const Config = Core.Config;
const VulkanBackend = @This();

core: Core,
transfer_ctx: TransferContext,
resource_manager: ResourceManager,
render_ctx: RenderContext,

pub fn init(allocator: std.mem.Allocator, config: Config, wsi_support: wsi.Support) !VulkanBackend {
    const core = try Core.init(config, wsi_support);
    errdefer core.deinit();

    var transfer_context = try TransferContext.init(allocator, core.handles(), default_staging_buffer_size);
    errdefer transfer_context.deinit();

    var resource_manager = ResourceManager.init(allocator, core.handles());
    errdefer resource_manager.deinit();

    var render_ctx = try RenderContext.init(allocator, core.handles());
    errdefer render_ctx.deinit();

    return .{
        .core = core,
        .resource_manager = resource_manager,
        .transfer_ctx = transfer_context,
        .render_ctx = render_ctx,
    };
}

pub fn deinit(self: *VulkanBackend) void {
    self.core.device.deviceWaitIdle() catch {};

    self.render_ctx.deinit();
    self.resource_manager.deinit();
    self.transfer_ctx.deinit();
    self.core.deinit();
}

pub fn submit(self: *VulkanBackend, frame_index: usize) !void {
    errdefer self.render_ctx.cancelFrame();

    var render_frame_ctx = self.render_ctx.currentFrameContext() orelse return error.NoActiveFrame;

    self.resource_manager.transitionPresentAttachments(render_frame_ctx.cmd_buffer, frame_index);

    const allocator = render_frame_ctx.arena.allocator();

    var submission = Queue.SubmissionBuilder.init(allocator);
    defer submission.deinit();

    try self.resource_manager.addActiveSwapchainSync(&submission, frame_index);
    try self.transfer_ctx.flush(&submission);
    try self.render_ctx.flush(&submission);

    const ticket = try self.core.graphics_queue.submit(&submission);

    try self.resource_manager.presentActiveSwapchains(frame_index, ticket);
}

pub fn createSurface(self: *VulkanBackend, surface_provider: wsi.SurfaceProvider, surface_handle: Gfx.wsi.SurfaceHandle) anyerror!void {
    try self.resource_manager.createSwapchain(surface_provider, surface_handle);
}

pub fn graphicsContext(self: *VulkanBackend) Gfx.Context {
    return .{
        .ctx = self,
        .vtab = &ctx_vtab,
    };
}

pub fn beginRendering(self: *VulkanBackend) !Renderer {
    try self.render_ctx.begin();
    return .{
        .ctx = self,
        .vtab = &renderer_vtab,
    };
}

pub fn endRendering(self: *VulkanBackend) !void {
    self.resource_manager.transitionPresentAttachments(self.render_ctx.currentFrameContext().?.cmd_buffer, self.render_ctx.frame_index);
    try self.render_ctx.end();
}

pub fn waitDeviceIdle(self: *const VulkanBackend) void {
    self.core.device.deviceWaitIdle() catch {};
}

//############ Context interface ################################################3

fn destroySurface(ctx: *anyopaque, surface_handle: Gfx.wsi.SurfaceHandle) void {
    const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
    self.resource_manager.destroySwapchain(surface_handle);
}

fn surfaceSize(ctx: *anyopaque, surface_handle: Gfx.wsi.SurfaceHandle) !math.Size2Du {
    const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
    const swapchain = self.resource_manager.getSwapchain(surface_handle) orelse return error.MissingSurface;
    return swapchain.size;
}

fn resizeSurface(ctx: *anyopaque, surface_handle: Gfx.wsi.SurfaceHandle, size: math.Size2Du) !void {
    const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
    const swapchain = self.resource_manager.getSwapchain(surface_handle) orelse return error.MissingSurface;
    swapchain.resize(size);
}

fn createStaticBuffer(ctx: *anyopaque, buffer_handle: Gfx.Buffer.Handle, usage: Gfx.Buffer.Binding, size: usize) anyerror!void {
    const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
    try self.resource_manager.createStaticBuffer(buffer_handle, usage, size);
    errdefer self.resource_manager.destroyBuffer(buffer_handle);
}
fn createDynamicBuffer(ctx: *anyopaque, buffer_handle: Gfx.Buffer.Handle, size: usize, usage: Gfx.Buffer.Binding) anyerror!void {
    const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
    _ = try self.resource_manager.createDynamicBuffer(buffer_handle, usage, size);
}

fn uploadBuffer(ctx: *anyopaque, buffer_handle: Gfx.Buffer.Handle, offset: u64, size: usize, reader: *std.Io.Reader) anyerror!void {
    const self: *VulkanBackend = @ptrCast(@alignCast(ctx));

    if (self.resource_manager.mappedBufferMemory(buffer_handle) != null) {
        try self.resource_manager.uploadHostVisibleBuffer(buffer_handle, offset, size, reader);
        return;
    }

    const buffer = self.resource_manager.getBuffer(buffer_handle) orelse return error.BufferNotFound;
    try self.transfer_ctx.uploadBuffer(buffer, offset, size, reader);
}

fn destroyBuffer(ctx: *anyopaque, buffer_handle: Gfx.Buffer.Handle) void {
    const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
    assert(!self.transfer_ctx.hasPendingBatch(), "Cannot destroy buffer {f} while transfer uploads are pending", .{buffer_handle});
    self.resource_manager.destroyBuffer(buffer_handle);
}

fn createGraphicsPipeline(ctx: *anyopaque, pipeline_handle: Gfx.Pipeline.Handle, desc: Gfx.Pipeline.GraphicsDesc) anyerror!void {
    const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
    try self.resource_manager.createGraphicsPipeline(pipeline_handle, desc);
}

fn destroyPipeline(ctx: *anyopaque, pipeline_handle: Gfx.Pipeline.Handle) void {
    const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
    self.resource_manager.destroyPipeline(pipeline_handle);
}

//############################### Renderer Interface #########################################################

fn beginRenderPass(ctx: *anyopaque, desc: Renderer.RenderPass.Desc) anyerror!void {
    const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
    try self.render_ctx.beginRenderPass(&self.resource_manager, desc);
}

fn endRenderPass(ctx: *anyopaque) void {
    const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
    self.render_ctx.endRenderPass();
}

fn bindPipeline(ctx: *anyopaque, pipeline_handle: Gfx.Pipeline.Handle) anyerror!void {
    const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
    self.render_ctx.bindPipeline(pipeline_handle);
}

fn bindVertexBuffer(ctx: *anyopaque, buffer_handle: Gfx.Buffer.Handle, offset: u64) anyerror!void {
    const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
    self.render_ctx.bindVertexBuffer(buffer_handle, offset);
}

fn bindIndexBuffer(ctx: *anyopaque, buffer_handle: Gfx.Buffer.Handle, offset: u64, index_type: Renderer.IndexType) anyerror!void {
    const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
    self.render_ctx.bindIndexBuffer(buffer_handle, offset, index_type);
}

fn draw(ctx: *anyopaque, vertex_count: u32, instance_count: u32, first_vertex: u32, first_instance: u32) anyerror!void {
    const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
    self.render_ctx.draw(vertex_count, instance_count, first_vertex, first_instance);
}

fn drawIndexed(ctx: *anyopaque, index_count: u32, instance_count: u32, first_index: u32, vertex_offset: i32, first_instance: u32) anyerror!void {
    const self: *VulkanBackend = @ptrCast(@alignCast(ctx));
    self.render_ctx.drawIndexed(index_count, instance_count, first_index, vertex_offset, first_instance);
}

//##########################################################################################################

const ctx_vtab = Gfx.Context.VTab{
    .destroySurface = &destroySurface,
    .surfaceSize = &surfaceSize,
    .resizeSurface = &resizeSurface,
    .createStaticBuffer = &createStaticBuffer,
    .createDynamicBuffer = &createDynamicBuffer,
    .uploadBuffer = &uploadBuffer,
    .destroyBuffer = &destroyBuffer,
    .createGraphicsPipeline = createGraphicsPipeline,
    .destroyPipeline = destroyPipeline,
};

const renderer_vtab = Renderer.VTab{
    .beginRenderPass = &beginRenderPass,
    .endRenderPass = &endRenderPass,
    .bindPipeline = &bindPipeline,
    .bindVertexBuffer = &bindVertexBuffer,
    .bindIndexBuffer = &bindIndexBuffer,
    .draw = &draw,
    .drawIndexed = &drawIndexed,
};

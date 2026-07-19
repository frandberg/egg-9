const std = @import("std");
const math = @import("math");
const utils = @import("utils");
const wsi = @import("window_system_integration.zig");
const engine = @import("engine");
const Gfx = engine.Graphics;
const Core = @import("Core.zig");
const ResourceManager = @import("../Resources/Manager.zig");
const TransferContext = @import("TransferContext.zig").Default;
const FrameContext = @import("FrameContext.zig");
const RenderPass = @import("RenderPass.zig");
const Queue = @import("Queue.zig");

const GfxContext = Gfx.Context;
const VulkanContext = @This();

const assert = utils.assert;

pub const vulkan_api_id = Gfx.ApiId.generate(.vulkan, @typeName(@This()));
const default_staging_buffer_size = 16 * 1024 * 1024;

pub const Config = Core.Config;

frame_index: usize = 0,
core: Core,
resource_manager: ResourceManager,
transfer_context: TransferContext,
frame_context: FrameContext,
debug_in_frame: bool,

pub fn init(allocator: std.mem.Allocator, config: Config, wsi_support: wsi.Support) !VulkanContext {
    const core = try Core.init(config, wsi_support);
    errdefer core.deinit();

    var resource_manager = ResourceManager.init(allocator, core.handles());
    errdefer resource_manager.deinit();

    var transfer_context = try TransferContext.init(allocator, core.handles(), default_staging_buffer_size);
    errdefer transfer_context.deinit();

    var frame_context = try FrameContext.init(allocator, core.handles(), core.graphics_queue.family_index);
    errdefer frame_context.deinit();

    return .{
        .core = core,
        .resource_manager = resource_manager,
        .transfer_context = transfer_context,
        .frame_context = frame_context,
        .debug_in_frame = false,
    };
}

pub fn deinit(self: *VulkanContext) void {
    self.frame_context.deinit();
    self.transfer_context.deinit();
    self.resource_manager.deinit();
    self.core.deinit();
}

pub fn graphicsContext(self: *VulkanContext) GfxContext {
    return .{
        .ctx = self,
        .vtab = &vtab,
    };
}

pub fn createSurface(self: *VulkanContext, surface_provider: wsi.SurfaceProvider, surface_handle: Gfx.wsi.SurfaceHandle) anyerror!void {
    try self.resource_manager.createSwapchain(surface_provider, surface_handle);
}

fn destroySurface(ctx: *anyopaque, surface_handle: Gfx.wsi.SurfaceHandle) void {
    const self: *VulkanContext = @ptrCast(@alignCast(ctx));
    self.resource_manager.destroySwapchain(surface_handle);
}

fn api() Gfx.ApiId {
    return vulkan_api_id;
}

fn beginFrame(ctx: *anyopaque) !void {
    const self: *VulkanContext = @ptrCast(@alignCast(ctx));
    assert(!self.debug_in_frame, "Frame already begun", .{});

    try self.frame_context.beginFrame(self.frame_index);

    self.debug_in_frame = true;
}

fn endFrame(ctx: *anyopaque) !void {
    const self: *VulkanContext = @ptrCast(@alignCast(ctx));
    assert(self.debug_in_frame, "No frame begun", .{});
    errdefer {
        self.frame_context.cancelFrame();
        self.debug_in_frame = false;
    }

    var frame = self.frame_context.currentFrame() orelse return error.NoActiveFrame;

    self.resource_manager.transitionPresentAttachments(frame.cmd_buffer, self.frame_index);

    const allocator = frame.arena.allocator();

    var submission = Queue.SubmissionBuilder.init(allocator);
    defer submission.deinit();

    try self.resource_manager.addActiveSwapchainSync(&submission, self.frame_index);
    try self.transfer_context.flush(&submission);
    try self.frame_context.endFrame(&submission);

    const ticket = try self.core.graphics_queue.submit(&submission);

    try self.resource_manager.presentActiveSwapchains(self.frame_index, ticket);
    self.debug_in_frame = false;
    self.frame_index += 1;
}

fn waitIdle(ctx: *anyopaque) !void {
    const self: *VulkanContext = @ptrCast(@alignCast(ctx));
    try self.core.device.deviceWaitIdle();
}

fn surfaceSize(ctx: *anyopaque, surface_handle: Gfx.wsi.SurfaceHandle) !math.Size2Du {
    const self: *VulkanContext = @ptrCast(@alignCast(ctx));
    const swapchain = self.resource_manager.getSwapchain(surface_handle) orelse return error.MissingSurface;
    return swapchain.size;
}

fn resizeSurface(ctx: *anyopaque, surface_handle: Gfx.wsi.SurfaceHandle, size: math.Size2Du) !void {
    const self: *VulkanContext = @ptrCast(@alignCast(ctx));
    const swapchain = self.resource_manager.getSwapchain(surface_handle) orelse return error.MissingSurface;
    swapchain.resize(size);
}

fn beginRenderPass(ctx: *anyopaque, desc: Gfx.RenderPass.Desc) anyerror!?Gfx.RenderPass {
    const self: *VulkanContext = @ptrCast(@alignCast(ctx));
    if (!self.debug_in_frame) {
        return error.NoActiveFrame;
    }
    const frame = self.frame_context.currentFrame() orelse return error.NoActiveFrame;
    return try RenderPass.begin(&self.core.handles(), &self.resource_manager, frame, self.frame_index, desc);
}

fn createStaticBuffer(ctx: *anyopaque, buffer_handle: Gfx.Buffer.Handle, usage: Gfx.Buffer.Binding, size: usize, reader: *std.Io.Reader) anyerror!void {
    const self: *VulkanContext = @ptrCast(@alignCast(ctx));
    const buffer = try self.resource_manager.createStaticBuffer(buffer_handle, usage, size);
    errdefer self.resource_manager.destroyBuffer(buffer_handle);
    try self.transfer_context.uploadBuffer(buffer, 0, size, reader);
}
fn createDynamicBuffer(ctx: *anyopaque, buffer_handle: Gfx.Buffer.Handle, size: usize, usage: Gfx.Buffer.Binding) anyerror!void {
    const self: *VulkanContext = @ptrCast(@alignCast(ctx));
    _ = try self.resource_manager.createDynamic(buffer_handle, usage, size);
}

fn uploadBuffer(ctx: *anyopaque, buffer_handle: Gfx.Buffer.Handle, offset: u64, size: usize, reader: *std.Io.Reader) anyerror!void {
    const self: *VulkanContext = @ptrCast(@alignCast(ctx));

    if (self.resource_manager.mappedBufferMemory(buffer_handle) != null) {
        try self.resource_manager.uploadHostVisibleBuffer(buffer_handle, offset, size, reader);
        return;
    }

    const buffer = self.resource_manager.getBuffer(buffer_handle) orelse return error.BufferNotFound;
    try self.transfer_context.uploadBuffer(buffer, offset, size, reader);
}

fn destroyBuffer(ctx: *anyopaque, buffer_handle: Gfx.Buffer.Handle) void {
    const self: *VulkanContext = @ptrCast(@alignCast(ctx));
    assert(!self.transfer_context.hasPendingBatch(), "Cannot destroy buffer {f} while transfer uploads are pending", .{buffer_handle});
    self.resource_manager.destroyBuffer(buffer_handle);
}

fn createGraphicsPipeline(ctx: *anyopaque, pipeline_handle: Gfx.Pipeline.Handle, desc: Gfx.Pipeline.GraphicsDesc) anyerror!void {
    const self: *VulkanContext = @ptrCast(@alignCast(ctx));
    try self.resource_manager.createGraphicsPipeline(pipeline_handle, desc);
}

fn destroyPipeline(ctx: *anyopaque, pipeline_handle: Gfx.Pipeline.Handle) void {
    const self: *VulkanContext = @ptrCast(@alignCast(ctx));
    self.resource_manager.destroyPipeline(pipeline_handle);
}

const vtab: GfxContext.VTab = .{
    .api = &api,
    .destroySurface = &destroySurface,
    .beginFrame = &beginFrame,
    .endFrame = &endFrame,
    .waitIdle = &waitIdle,
    .surfaceSize = &surfaceSize,
    .resizeSurface = &resizeSurface,
    .beginRenderPass = &beginRenderPass,
    .createStaticBuffer = &createStaticBuffer,
    .createDynamicBuffer = &createDynamicBuffer,
    .uploadBuffer = &uploadBuffer,
    .destroyBuffer = &destroyBuffer,
    .createGraphicsPipeline = createGraphicsPipeline,
    .destroyPipeline = destroyPipeline,
};

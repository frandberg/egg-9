const std = @import("std");
const math = @import("math");
const utils = @import("utils");
const wsi = @import("window_system_integration.zig");
const engine = @import("engine");
const Gfx = engine.Graphics;
const ContextCore = @import("ContextCore.zig");
const ResourceManager = @import("../Resources/Manager.zig");
const common = @import("../common.zig");
const Frame = @import("Frame.zig");
const RenderPass = @import("RenderPass.zig");

const GfxContext = Gfx.Context;
const VulkanContext = @This();

const log = std.log.scoped(.vk_context);
const assert = utils.assert;

pub const vulkan_api_id = Gfx.ApiId.generate(.vulkan, @typeName(@This()));
const max_frames_in_flight = common.max_frames_in_flight;

pub const Config = ContextCore.Config;

frame_index: usize = 0,
core: ContextCore,
resource_manager: ResourceManager,
frames: [max_frames_in_flight]Frame,
debug_in_frame: bool,

pub fn init(allocator: std.mem.Allocator, config: Config, wsi_support: wsi.Support) !VulkanContext {
    const core = try ContextCore.init(config, wsi_support);
    const resource_manager = ResourceManager.init(allocator);

    var frames: [max_frames_in_flight]Frame = undefined;
    for (0..max_frames_in_flight) |i| {
        frames[i] = Frame.init(allocator, core.device, core.graphics_queue.family_index, core.vk_allocator);
    }

    return .{
        .core = core,
        .resource_manager = resource_manager,
        .frames = frames,
        .debug_in_frame = false,
    };
}

pub fn deinit(self: *VulkanContext) void {
    for (&self.frames) |*frame| {
        frame.deinit(self.core.vk_allocator);
    }
    self.resource_manager.deinit(&self.core);
    self.core.deinit();
}

pub fn graphicsContext(self: *VulkanContext) GfxContext {
    return .{
        .ctx = self,
        .vtab = &vtab,
    };
}

pub fn createSurface(self: *VulkanContext, surface_provider: wsi.SurfaceProvider, surface_handle: Gfx.wsi.SurfaceHandle) anyerror!void {
    try self.resource_manager.createSwapchain(&self.core, surface_provider, surface_handle);
}

fn destroySurface(ctx: *anyopaque, surface_handle: Gfx.wsi.SurfaceHandle) void {
    const self: *VulkanContext = @ptrCast(@alignCast(ctx));
    self.resource_manager.destroySwapchain(&self.core, surface_handle);
}

fn api() Gfx.ApiId {
    return vulkan_api_id;
}

fn beginFrame(ctx: *anyopaque) !void {
    const self: *VulkanContext = @ptrCast(@alignCast(ctx));
    assert(!self.debug_in_frame, "Frame already begun", .{});
    var frame = self.getFrame(self.frame_index);

    try frame.begin();

    self.debug_in_frame = true;
}

fn endFrame(ctx: *anyopaque) !void {
    const self: *VulkanContext = @ptrCast(@alignCast(ctx));
    assert(self.debug_in_frame, "No frame begun", .{});
    var frame = self.getFrame(self.frame_index);
    assert(frame.current_render_pass == null, "Render pass left active at end of frame", .{});

    self.resource_manager.transitionPresentAttachments(frame.cmd_buffer, self.frame_index);

    try frame.end(self.core.graphics_queue.handle);

    try self.resource_manager.presentActiveSwapchains(&self.core, self.frame_index);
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

fn getFrame(self: *VulkanContext, frame_index: usize) *Frame {
    return &self.frames[frame_index % max_frames_in_flight];
}

fn beginRenderPass(ctx: *anyopaque, desc: Gfx.RenderPassDesc) anyerror!?Gfx.RenderPass {
    const self: *VulkanContext = @ptrCast(@alignCast(ctx));
    if (!self.debug_in_frame) {
        return error.NoActiveFrame;
    }
    return try RenderPass.begin(&self.core, &self.resource_manager, self.getFrame(self.frame_index), self.frame_index, desc);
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
};

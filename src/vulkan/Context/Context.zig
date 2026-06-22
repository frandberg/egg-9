const std = @import("std");
const utils = @import("utils");
const wsi = @import("window_system_integration.zig");
const engine = @import("engine");
const Gfx = engine.Graphics;
const ContextCore = @import("ContextCore.zig");
const ResourceManager = @import("../Resources/Manager.zig");
const common = @import("../common.zig");
const Frame = @import("Frame.zig");

const SurfaceHandle = engine.Graphics.wsi.SurfaceHandle;
const RenderTargetHandle = engine.Graphics.RenderTargetHandle;

const GfxContext = Gfx.Context;
const VulkanContext = @This();

const log = std.log.scoped(.vk_context);
const assert = utils.assert;

pub const vulkan_api_id = Gfx.ApiId.generate(.vulkan, @typeName(@This()));
const max_frames_in_flight = common.max_frames_in_flight;

pub const Config = ContextCore.Config;

frame_allocator: std.heap.ArenaAllocator,
frame_index: usize = 0,
core: ContextCore,
resource_manager: ResourceManager,
frame_handles: [max_frames_in_flight]Frame.Handles,
frame_sync: Frame.Sync,
debug_in_frame: bool,

pub fn init(allocator: std.mem.Allocator, config: Config, wsi_support: wsi.Support) !VulkanContext {
    const core = try ContextCore.init(config, wsi_support);
    const resource_manager = ResourceManager.init(allocator);

    var frame_handles: [max_frames_in_flight]Frame.Handles = undefined;
    for (0..max_frames_in_flight) |i| {
        frame_handles[i] = try Frame.Handles.init(core.device, core.graphics_queue.family_index, core.vk_allocator);
    }

    var frame_allocator = std.heap.ArenaAllocator.init(allocator);
    errdefer frame_allocator.deinit();
    return .{
        .frame_allocator = frame_allocator,
        .core = core,
        .resource_manager = resource_manager,
        .frame_handles = frame_handles,
        .debug_in_frame = false,
        .frame_sync = .{},
    };
}

pub fn deinit(self: *VulkanContext) void {
    for (&self.frame_handles) |*handles| {
        handles.deinit(self.core.device, self.core.vk_allocator);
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

fn beginFrame(ctx: *anyopaque) void {
    const self: *VulkanContext = @ptrCast(@alignCast(ctx));
    assert(!self.debug_in_frame, "Frame already begun", .{});
    var frame = self.getFrame(self.frame_index);
    frame.begin() catch {
        std.debug.print("faild begin frame\n", .{});
        unreachable;
    };

    self.debug_in_frame = true;
}

fn endFrame(ctx: *anyopaque) void {
    const self: *VulkanContext = @ptrCast(@alignCast(ctx));
    assert(self.debug_in_frame, "No frame begun", .{});
    var frame = self.getFrame(self.frame_index);
    self.debug_in_frame = false;
    frame.end(self.core.graphics_queue.handle) catch {
        std.debug.print("faild end frame\n", .{});
        unreachable;
    };
    _ = self.frame_allocator.reset(.free_all);
    self.frame_index += 1;
}

fn getFrame(self: *VulkanContext, frame_index: usize) Frame {
    const handles = self.frame_handles[frame_index % max_frames_in_flight];
    return .{
        .allocator = self.frame_allocator.allocator(),
        .device = self.core.device,
        .cmd_pool = handles.cmd_pool,
        .cmd_buffer = handles.cmd_buffer,
        .in_flight_fence = handles.in_flight_fence,
        .sync = &self.frame_sync,
    };
}

const vtab: GfxContext.VTab = .{
    .api = &api,
    .destroySurface = &destroySurface,
    .beginFrame = &beginFrame,
    .endFrame = &endFrame,
};

const std = @import("std");
const wsi = @import("window_system_integration.zig");
const engine = @import("engine");
const Gfx = engine.Graphics;
const ContextCore = @import("ContextCore.zig");
const ResourceManager = @import("../Resources/Manager.zig");
const common = @import("../common.zig");
const Frame = @import("Frame.zig");

const GfxContext = Gfx.Context;
const VulkanContext = @This();

pub const vulkan_api_id = Gfx.ApiId.generate(.vulkan, @typeName(@This()));
const max_frames_in_flight = common.max_frames_in_flight;

pub const Config = ContextCore.Config;

core: ContextCore,
resource_manager: ResourceManager,
frames: [max_frames_in_flight]Frame,

pub fn init(allocator: std.mem.Allocator, config: Config, wsi_support: wsi.Support) !VulkanContext {
    const core = try ContextCore.init(config, wsi_support);
    const resource_manager = ResourceManager.init(allocator);

    var frames: [max_frames_in_flight]Frame = undefined;
    for (&frames) |*frame| {
        frame.* = try Frame.init(core.device, core.graphics_queue.family_index, core.vk_allocator);
    }
    return .{
        .core = core,
        .resource_manager = resource_manager,
        .frames = frames,
    };
}

pub fn deinit(self: *VulkanContext) void {
    for (&self.frames) |*frame| {
        frame.deinit(self.core.device, self.core.vk_allocator);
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

const vtab: GfxContext.VTab = .{
    .api = &api,
    .destroySurface = &destroySurface,
};

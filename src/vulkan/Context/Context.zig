const std = @import("std");
const wsi = @import("window_system_integration.zig");
const gfx = @import("graphics");
const ContextCore = @import("ContextCore.zig");
const ResourceManager = @import("../Resources/Manager.zig");

const VulkanContext = @This();

const vulkan_api_id = gfx.ApiId.generate(.vulkan, @typeName(@This()));

pub const Config = ContextCore.Config;

core: ContextCore,
resource_manager: ResourceManager,

pub fn init(allocator: std.mem.Allocator, config: Config, wsi_support: wsi.Support) !VulkanContext {
    const core = try ContextCore.init(config, wsi_support);
    const resource_manager = ResourceManager.init(allocator);

    std.debug.print("size of ContextCore: {}\n", .{@sizeOf(ContextCore)});

    return .{
        .core = core,
        .resource_manager = resource_manager,
    };
}

pub fn deinit(self: *VulkanContext) void {
    self.resource_manager.deinit(&self.core);
    self.core.deinit();
}

pub fn graphicsContext(self: *VulkanContext) gfx.Context {
    return .{
        .ctx = self,
        .vtab = &vtab,
    };
}

pub fn createSurface(self: *VulkanContext, surface_provider: wsi.SurfaceProvider, surface_handle: gfx.wsi.SurfaceHandle) anyerror!void {
    try self.resource_manager.createSwapchain(&self.core, surface_provider, surface_handle);
}

fn api() gfx.ApiId {
    return vulkan_api_id;
}

const vtab: gfx.Context.VTab = .{
    .api = &api,
};

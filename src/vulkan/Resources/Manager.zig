const std = @import("std");
const Swapchain = @import("Swapchain.zig");

const gfx = @import("graphics");
const ContextCore = @import("../Context/ContextCore.zig");
const wsi = @import("../Context/window_system_integration.zig");

const ResourceManager = @This();
const SwapchainMap = std.array_hash_map.Auto(gfx.wsi.SurfaceHandle, Swapchain);

allocator: std.mem.Allocator,
swapchains: SwapchainMap = .empty,

pub fn init(allocator: std.mem.Allocator) ResourceManager {
    return .{
        .allocator = allocator,
    };
}

pub fn deinit(self: *ResourceManager, ctx_core: *const ContextCore) void {
    for (self.swapchains.values()) |swapchain| {
        swapchain.deinit(ctx_core);
    }
    self.swapchains.deinit(self.allocator);
}

pub fn createSwapchain(self: *ResourceManager, ctx_core: *const ContextCore, surface_provider: wsi.SurfaceProvider, surface_handle: gfx.wsi.SurfaceHandle) !void {
    if (self.swapchains.contains(surface_handle)) {
        return error.AlreadyExists;
    }
    const swaphcain = try Swapchain.init(ctx_core, surface_provider);
    errdefer swaphcain.deinit(ctx_core);
    try self.swapchains.put(self.allocator, surface_handle, swaphcain);
}

pub fn destroySwapchain(self: *ResourceManager, ctx_core: *const ContextCore, surface_handle: gfx.SurfaceHandle) !void {
    const swapchain = try self.swapchains.get(surface_handle);
    swapchain.deinit(ctx_core);
    self.swapchains.remove(surface_handle);
}

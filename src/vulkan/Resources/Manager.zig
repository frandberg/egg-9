const std = @import("std");
const vk = @import("vulkan");
const Swapchain = @import("Swapchain.zig");

const engine = @import("engine");
const Gfx = engine.Graphics;
const ContextCore = @import("../Context/ContextCore.zig");
const wsi = @import("../Context/window_system_integration.zig");

const log = std.log.scoped(.vulkan_resource_manager);
const ResourceManager = @This();
const SwapchainMap = std.array_hash_map.Auto(Gfx.wsi.SurfaceHandle, Swapchain);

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

pub fn createSwapchain(self: *ResourceManager, ctx_core: *const ContextCore, surface_provider: wsi.SurfaceProvider, surface_handle: Gfx.wsi.SurfaceHandle) !void {
    if (self.swapchains.contains(surface_handle)) {
        return error.AlreadyExists;
    }
    const swaphcain = try Swapchain.init(ctx_core, surface_provider);
    errdefer swaphcain.deinit(ctx_core);
    try self.swapchains.put(self.allocator, surface_handle, swaphcain);
}

pub fn destroySwapchain(self: *ResourceManager, ctx_core: *const ContextCore, surface_handle: Gfx.wsi.SurfaceHandle) void {
    const swapchain = self.swapchains.get(surface_handle) orelse {
        log.warn("Trying to destroy non existant swapchain: {f}", .{surface_handle});
        return;
    };
    swapchain.deinit(ctx_core);
    _ = self.swapchains.swapRemove(surface_handle);
}

pub fn getSwapchain(self: *ResourceManager, surface_handle: Gfx.wsi.SurfaceHandle) ?*Swapchain {
    return self.swapchains.getPtr(surface_handle);
}

pub fn transitionPresentAttachments(self: *ResourceManager, cmd_buffer: vk.CommandBufferProxy, frame_index: usize) void {
    for (self.swapchains.values()) |*swapchain| {
        if (swapchain.activeAttachment(frame_index)) |attachment| {
            attachment.transition(cmd_buffer, .present);
        }
    }
}

pub fn presentActiveSwapchains(self: *ResourceManager, ctx_core: *const ContextCore, frame_index: usize) !void {
    for (self.swapchains.values()) |*swapchain| {
        if (swapchain.activeAttachment(frame_index) != null) {
            try swapchain.present(ctx_core, frame_index);
        }
    }
}

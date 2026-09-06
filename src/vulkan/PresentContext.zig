const std = @import("std");
const math = @import("math");
const engine_core = @import("core");

const core = @import("core.zig");
const Queue = @import("Queue.zig");
const wsi = @import("window_system_integration.zig");
const Swapchain = @import("Resources/Swapchain.zig");
const Image = @import("Resources/Image.zig");
const format = @import("format.zig");

const Gfx = engine_core.Graphics;
const PresentContext = @This();

const log = std.log.scoped(.vulkan_present_context);
const SwapchainMap = std.array_hash_map.Auto(Gfx.SurfaceHandle, Swapchain);

allocator: std.mem.Allocator,
core_handles: core.Handles,
swapchains: SwapchainMap = .empty,

pub const AcquiredAttachment = struct {
    image: *Image,
    final_usage: Image.Usage,
};

pub fn init(allocator: std.mem.Allocator, core_handles: core.Handles) PresentContext {
    return .{
        .allocator = allocator,
        .core_handles = core_handles,
        .swapchains = .empty,
    };
}

pub fn deinit(self: *PresentContext) void {
    for (self.swapchains.values()) |*swapchain| {
        swapchain.deinit(&self.core_handles);
    }
    self.swapchains.deinit(self.allocator);
}

pub fn createSurfaceForGlfwWindow(self: *PresentContext, window: *wsi.GlfwWindow, surface_handle: Gfx.SurfaceHandle) !void {
    if (self.swapchains.contains(surface_handle)) return error.AlreadyExists;

    const surface = try wsi.createSurfaceForGlfwWindow(window, self.core_handles.instance.handle);
    const size = wsi.framebufferSizeForGlfwWindow(window);

    const swapchain = try Swapchain.init(&self.core_handles, surface, size);
    errdefer swapchain.deinit(&self.core_handles);

    try self.swapchains.put(self.allocator, surface_handle, swapchain);
}

pub fn destroySurface(self: *PresentContext, surface_handle: Gfx.SurfaceHandle) void {
    self.core_handles.device.deviceWaitIdle() catch |err| {
        log.err("Failed to wait idle before destroying surface {f}: {}", .{ surface_handle, err });
        return;
    };

    const kv = self.swapchains.fetchSwapRemove(surface_handle) orelse {
        log.warn("Trying to destroy non-existent surface: {f}", .{surface_handle});
        return;
    };
    var swapchain = kv.value;
    swapchain.deinit(&self.core_handles);
}

pub fn surfaceSize(self: *PresentContext, surface_handle: Gfx.SurfaceHandle) !math.Size2Du {
    const swapchain = self.getSwapchain(surface_handle) orelse return error.MissingSurface;
    return swapchain.size;
}

pub fn surfaceFormat(self: *PresentContext, surface_handle: Gfx.SurfaceHandle) !Gfx.Format.Color {
    const swapchain = self.getSwapchain(surface_handle) orelse return error.MissingSurface;
    const color_format = try format.fromVulkanColor(swapchain.format);
    return color_format;
}

pub fn resizeSurface(self: *PresentContext, surface_handle: Gfx.SurfaceHandle, size: math.Size2Du) !void {
    const swapchain = self.getSwapchain(surface_handle) orelse return error.MissingSurface;
    swapchain.resize(size);
}

pub fn acquireSurfaceAttachment(self: *PresentContext, surface_handle: Gfx.SurfaceHandle, frame_index: usize) !?AcquiredAttachment {
    const swapchain = self.getSwapchain(surface_handle) orelse return error.MissingSwapchain;
    _ = frame_index;
    const image = try swapchain.getAttachment(&self.core_handles) orelse return null;
    return .{
        .image = image,
        .final_usage = .present,
    };
}

pub fn addActiveSwapchainSync(self: *PresentContext, builder: *Queue.SubmissionBuilder) !void {
    for (self.swapchains.values()) |*swapchain| {
        if (swapchain.hasAcquiredImage()) {
            try swapchain.addSync(&self.core_handles, builder);
        }
    }
}

pub fn present(self: *PresentContext) !void {
    const present_queue = self.core_handles.present_queue orelse return error.MissingPresentQueue;
    const swapchains = self.swapchains.values();
    var dirty = try std.DynamicBitSet.initEmpty(self.allocator, swapchains.len);
    defer dirty.deinit();

    for (swapchains, 0..) |*swapchain, i| {
        try swapchain.present(present_queue);
        if (swapchain.dirty) {
            dirty.set(i);
        }
    }
    if (dirty.count() == 0) return;
    try self.core_handles.device.queueWaitIdle(present_queue.handle.handle);

    var dirty_iter = dirty.iterator(.{});

    while (dirty_iter.next()) |i| {
        try swapchains[i].reinit(&self.core_handles);
    }
}

fn getSwapchain(self: *PresentContext, surface_handle: Gfx.SurfaceHandle) ?*Swapchain {
    return self.swapchains.getPtr(surface_handle);
}

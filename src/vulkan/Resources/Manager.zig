const std = @import("std");
const vk = @import("vulkan");
const Swapchain = @import("Swapchain.zig");

const engine = @import("engine");
const Gfx = engine.Graphics;
const Core = @import("../Context/Core.zig");
const Queue = @import("../Context/Queue.zig");
const wsi = @import("../Context/window_system_integration.zig");
const Buffer = @import("Buffer.zig");
const Pipeline = @import("Pipeline.zig");

const log = std.log.scoped(.vulkan_resource_manager);
const ResourceManager = @This();
const SwapchainMap = std.array_hash_map.Auto(Gfx.wsi.SurfaceHandle, Swapchain);
const BufferMap = std.AutoHashMapUnmanaged(Gfx.Buffer.Handle, Buffer);
const HostVisibleMemoryMap = std.AutoHashMapUnmanaged(Gfx.Buffer.Handle, []u8);
const PipelineMap = std.AutoHashMapUnmanaged(Gfx.Pipeline.Handle, Pipeline);

const BufferHandle = Gfx.Buffer.Handle;

allocator: std.mem.Allocator,
core_handles: Core.Handles,

swapchains: SwapchainMap = .empty,

buffers: BufferMap = .empty,
host_visible_buffer_memory: HostVisibleMemoryMap = .empty,

pipelines: PipelineMap = .empty,

pub fn init(allocator: std.mem.Allocator, core_handles: Core.Handles) ResourceManager {
    return .{
        .allocator = allocator,
        .core_handles = core_handles,
        .swapchains = .empty,
        .buffers = .empty,
        .host_visible_buffer_memory = .empty,
    };
}

pub fn deinit(self: *ResourceManager) void {
    while (self.pipelines.count() != 0) {
        var it = self.pipelines.iterator();
        const handle = it.next().?.key_ptr.*;
        self.destroyPipeline(handle);
    }
    self.pipelines.deinit(self.allocator);

    while (self.buffers.count() != 0) {
        var it = self.buffers.iterator();
        const handle = it.next().?.key_ptr.*;
        self.destroyBuffer(handle);
    }
    self.host_visible_buffer_memory.deinit(self.allocator);
    self.buffers.deinit(self.allocator);

    for (self.swapchains.values()) |*swapchain| {
        swapchain.deinit(&self.core_handles);
    }
    self.swapchains.deinit(self.allocator);
}

pub fn createSwapchain(self: *ResourceManager, surface_provider: wsi.SurfaceProvider, surface_handle: Gfx.wsi.SurfaceHandle) !void {
    if (self.swapchains.contains(surface_handle)) {
        return error.AlreadyExists;
    }
    const swapchain = try Swapchain.init(&self.core_handles, surface_provider);
    errdefer swapchain.deinit(&self.core_handles);
    try self.swapchains.put(self.allocator, surface_handle, swapchain);
}

pub fn destroySwapchain(self: *ResourceManager, surface_handle: Gfx.wsi.SurfaceHandle) void {
    self.core_handles.device.deviceWaitIdle() catch |err| {
        log.err("Failed to wait idle before destroying swapchain {f}: {}", .{ surface_handle, err });
        return;
    };

    const kv = self.swapchains.fetchSwapRemove(surface_handle) orelse {
        log.warn("Trying to destroy non-existent swapchain: {f}", .{surface_handle});
        return;
    };
    const swapchain = kv.value;
    swapchain.deinit(&self.core_handles);
}

pub fn createStaticBuffer(self: *ResourceManager, buffer_handle: BufferHandle, binding: Gfx.Buffer.Binding, size: usize) !*Buffer {
    return try self.createBuffer(buffer_handle, &.{
        .size = @intCast(size),
        .usage_set = .{ .binding = binding, .transfer_dst = true },
        .memory_kind = .device_local,
        .initial_usage = .transfer_dst,
    });
}

pub fn createDynamic(self: *ResourceManager, buffer_handle: BufferHandle, binding: Gfx.Buffer.Binding, size: usize) !*Buffer {
    return try self.createBuffer(buffer_handle, &.{
        .size = @intCast(size),
        .usage_set = .{ .binding = binding },
        .memory_kind = .host_visible,
        .initial_usage = .{ .binding = binding },
    });
}

pub fn destroyBuffer(self: *ResourceManager, buffer_handle: BufferHandle) void {
    const buffer = if (self.buffers.fetchRemove(buffer_handle)) |kv|
        kv.value
    else {
        log.err("Trying to remove non-existent buffer: {f}", .{buffer_handle});
        return;
    };

    if (self.host_visible_buffer_memory.remove(buffer_handle)) {
        buffer.memory.unmap(self.core_handles.device);
    }
    buffer.destroy(&self.core_handles);
}

pub fn getBuffer(self: *const ResourceManager, buffer_handle: BufferHandle) ?*Buffer {
    return self.buffers.getPtr(buffer_handle);
}

pub fn mappedBufferMemory(self: *const ResourceManager, buffer_handle: BufferHandle) ?[]u8 {
    return self.host_visible_buffer_memory.get(buffer_handle);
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

pub fn addActiveSwapchainSync(self: *ResourceManager, builder: *Queue.SubmissionBuilder, frame_index: usize) !void {
    for (self.swapchains.values()) |*swapchain| {
        if (swapchain.activeAttachment(frame_index) != null) {
            try swapchain.addSync(builder, frame_index);
        }
    }
}

pub fn presentActiveSwapchains(self: *ResourceManager, frame_index: usize, submission: Queue.SubmissionTicket) !void {
    for (self.swapchains.values()) |*swapchain| {
        if (swapchain.activeAttachment(frame_index) != null) {
            try swapchain.present(&self.core_handles, frame_index, submission);
        }
    }
}

fn createBuffer(self: *ResourceManager, buffer_handle: BufferHandle, create_info: *const Buffer.CreateInfo) !*Buffer {
    if (self.buffers.contains(buffer_handle)) return error.BufferAlreadyExists;

    var buffer = try Buffer.create(&self.core_handles, create_info);
    errdefer buffer.destroy(&self.core_handles);

    if (create_info.memory_kind == .host_visible) {
        const mapped_memory = try buffer.memory.map(self.core_handles.device, 0, buffer.size);
        errdefer buffer.memory.unmap(self.core_handles.device);
        try self.host_visible_buffer_memory.put(self.allocator, buffer_handle, mapped_memory);
    }

    try self.buffers.put(self.allocator, buffer_handle, buffer);
    return self.buffers.getPtr(buffer_handle).?;
}

pub fn uploadHostVisibleBuffer(self: *ResourceManager, buffer_handle: BufferHandle, offset: u64, size: usize, reader: *std.Io.Reader) !void {
    const buffer = self.buffers.getPtr(buffer_handle) orelse return error.BufferNotFound;
    const mapped_memory = self.host_visible_buffer_memory.get(buffer_handle) orelse return error.BufferIsNotHostVisible;

    if (buffer.memory.kind != .host_visible) return error.BufferIsNotHostVisible;

    const offset_usize: usize = @intCast(offset);
    if (offset_usize + size > mapped_memory.len) return error.UploadOutOfBounds;

    try reader.readSliceAll(mapped_memory[offset_usize..][0..size]);
}

pub fn createGraphicsPipeline(self: *ResourceManager, pipeline_handle: Gfx.Pipeline.Handle, desc: Gfx.Pipeline.GraphicsDesc) !void {
    if (self.pipelines.contains(pipeline_handle)) return error.PipelineAlreadyExists;

    const pipeline = try Pipeline.createGraphics(self.allocator, self.core_handles.device, desc, self.core_handles.vk_allocator);
    errdefer pipeline.destroy(self.core_handles.device, self.core_handles.vk_allocator);

    try self.pipelines.put(self.allocator, pipeline_handle, pipeline);
}

pub fn getPipeline(self: *const ResourceManager, pipeline_handle: Gfx.Pipeline.Handle) ?*const Pipeline {
    return self.pipelines.getPtr(pipeline_handle);
}

pub fn destroyPipeline(self: *ResourceManager, pipeline_handle: Gfx.Pipeline.Handle) void {
    const pipeline = if (self.pipelines.fetchRemove(pipeline_handle)) |kv| kv.value else {
        log.err("Trying to destroy non existant pipeline", .{});
        return;
    };

    pipeline.destroy(self.core_handles.device, self.core_handles.vk_allocator);
}

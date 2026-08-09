const std = @import("std");
const vk = @import("vulkan");
const Swapchain = @import("Swapchain.zig");

const engine = @import("engine");
const Gfx = engine.Graphics;
const Core = @import("../Core.zig");
const Queue = @import("../Queue.zig");
const wsi = @import("../window_system_integration.zig");
const Buffer = @import("Buffer.zig");
const Pipeline = @import("Pipeline.zig");
const Texture = @import("Texture.zig");
const Sampler = @import("Sampler.zig");
const ShaderData = @import("ShaderData.zig");

const log = std.log.scoped(.vulkan_resource_manager);
const SwapchainMap = std.array_hash_map.Auto(Gfx.SurfaceHandle, Swapchain);
const BufferMap = std.AutoHashMapUnmanaged(Gfx.Buffer.Handle, Buffer);
const HostVisibleMemoryMap = std.AutoHashMapUnmanaged(Gfx.Buffer.Handle, []u8);
const PipelineMap = std.AutoHashMapUnmanaged(Gfx.Pipeline.Handle, Pipeline);
const TextureMap = std.AutoHashMapUnmanaged(Gfx.Texture.Handle, Texture);
const SamplerMap = std.AutoHashMapUnmanaged(Gfx.Sampler.Handle, Sampler);
const ShaderDataLayoutMap = std.AutoHashMapUnmanaged(Gfx.ShaderData.LayoutHandle, ShaderData.Layout);
const ShaderDataSetMap = std.AutoHashMapUnmanaged(Gfx.ShaderData.SetHandle, ShaderData.Set);

const ResourceManager = @This();

const BufferHandle = Gfx.Buffer.Handle;

allocator: std.mem.Allocator,
core_handles: Core.Handles,

swapchains: SwapchainMap = .empty,

buffers: BufferMap = .empty,
host_visible_buffer_memory: HostVisibleMemoryMap = .empty,
textures: TextureMap = .empty,
samplers: SamplerMap = .empty,
shader_data_layouts: ShaderDataLayoutMap = .empty,
shader_data_sets: ShaderDataSetMap = .empty,

pipelines: PipelineMap = .empty,

pub fn init(allocator: std.mem.Allocator, core_handles: Core.Handles) ResourceManager {
    return .{
        .allocator = allocator,
        .core_handles = core_handles,
        .swapchains = .empty,
        .buffers = .empty,
        .host_visible_buffer_memory = .empty,
        .textures = .empty,
        .samplers = .empty,
        .shader_data_layouts = .empty,
        .shader_data_sets = .empty,
    };
}

pub fn deinit(self: *ResourceManager) void {
    while (self.pipelines.count() != 0) {
        var it = self.pipelines.iterator();
        const handle = it.next().?.key_ptr.*;
        self.destroyPipeline(handle);
    }
    self.pipelines.deinit(self.allocator);

    while (self.shader_data_sets.count() != 0) {
        var it = self.shader_data_sets.iterator();
        const handle = it.next().?.key_ptr.*;
        self.destroyShaderDataSet(handle);
    }
    self.shader_data_sets.deinit(self.allocator);

    while (self.shader_data_layouts.count() != 0) {
        var it = self.shader_data_layouts.iterator();
        const handle = it.next().?.key_ptr.*;
        self.destroyShaderDataLayout(handle);
    }
    self.shader_data_layouts.deinit(self.allocator);

    while (self.samplers.count() != 0) {
        var it = self.samplers.iterator();
        const handle = it.next().?.key_ptr.*;
        self.destroySampler(handle);
    }
    self.samplers.deinit(self.allocator);

    while (self.textures.count() != 0) {
        var it = self.textures.iterator();
        const handle = it.next().?.key_ptr.*;
        self.destroyTexture(handle);
    }
    self.textures.deinit(self.allocator);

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

pub fn createSwapchain(self: *ResourceManager, surface_provider: wsi.SurfaceProvider, surface_handle: Gfx.SurfaceHandle) !void {
    if (self.swapchains.contains(surface_handle)) {
        return error.AlreadyExists;
    }
    const swapchain = try Swapchain.init(&self.core_handles, surface_provider);
    errdefer swapchain.deinit(&self.core_handles);
    try self.swapchains.put(self.allocator, surface_handle, swapchain);
}

pub fn destroySwapchain(self: *ResourceManager, surface_handle: Gfx.SurfaceHandle) void {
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

pub fn createStaticBuffer(self: *ResourceManager, buffer_handle: BufferHandle, binding: Gfx.Buffer.Binding, size: usize) !void {
    return try self.createBuffer(buffer_handle, &.{
        .size = @intCast(size),
        .usage_set = .{ .binding = binding, .transfer_dst = true },
        .memory_kind = .device_local,
        .initial_usage = .transfer_dst,
    });
}

pub fn createDynamicBuffer(self: *ResourceManager, buffer_handle: BufferHandle, binding: Gfx.Buffer.Binding, size: usize) !void {
    try self.createBuffer(buffer_handle, &.{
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

pub fn createTexture(self: *ResourceManager, texture_handle: Gfx.Texture.Handle, desc: Gfx.Texture.Desc) !void {
    if (self.textures.contains(texture_handle)) return error.TextureAlreadyExists;

    const texture = try Texture.create(&self.core_handles, desc);
    errdefer texture.destroy(&self.core_handles);

    try self.textures.put(self.allocator, texture_handle, texture);
}

pub fn getTexture(self: *const ResourceManager, texture_handle: Gfx.Texture.Handle) ?*Texture {
    return self.textures.getPtr(texture_handle);
}

pub fn destroyTexture(self: *ResourceManager, texture_handle: Gfx.Texture.Handle) void {
    const texture = if (self.textures.fetchRemove(texture_handle)) |kv| kv.value else {
        log.err("Trying to destroy non-existent texture: {f}", .{texture_handle});
        return;
    };

    texture.destroy(&self.core_handles);
}

pub fn createSampler(self: *ResourceManager, sampler_handle: Gfx.Sampler.Handle, desc: Gfx.Sampler.Desc) !void {
    if (self.samplers.contains(sampler_handle)) return error.SamplerAlreadyExists;

    const sampler = try Sampler.create(&self.core_handles, desc);
    errdefer sampler.destroy(&self.core_handles);

    try self.samplers.put(self.allocator, sampler_handle, sampler);
}

pub fn getSampler(self: *const ResourceManager, sampler_handle: Gfx.Sampler.Handle) ?*Sampler {
    return self.samplers.getPtr(sampler_handle);
}

pub fn destroySampler(self: *ResourceManager, sampler_handle: Gfx.Sampler.Handle) void {
    const sampler = if (self.samplers.fetchRemove(sampler_handle)) |kv| kv.value else {
        log.err("Trying to destroy non-existent sampler: {f}", .{sampler_handle});
        return;
    };

    sampler.destroy(&self.core_handles);
}

pub fn createShaderDataLayout(self: *ResourceManager, layout_handle: Gfx.ShaderData.LayoutHandle, desc: Gfx.ShaderData.LayoutDesc) !void {
    if (self.shader_data_layouts.contains(layout_handle)) return error.ShaderDataLayoutAlreadyExists;

    const layout = try ShaderData.Layout.create(self.allocator, &self.core_handles, desc);
    errdefer layout.destroy(self.allocator, &self.core_handles);

    try self.shader_data_layouts.put(self.allocator, layout_handle, layout);
}

pub fn getShaderDataLayout(self: *const ResourceManager, layout_handle: Gfx.ShaderData.LayoutHandle) ?*const ShaderData.Layout {
    return self.shader_data_layouts.getPtr(layout_handle);
}

pub fn destroyShaderDataLayout(self: *ResourceManager, layout_handle: Gfx.ShaderData.LayoutHandle) void {
    const layout = if (self.shader_data_layouts.fetchRemove(layout_handle)) |kv| kv.value else {
        log.err("Trying to destroy non-existent shader data layout: {f}", .{layout_handle});
        return;
    };

    layout.destroy(self.allocator, &self.core_handles);
}

pub fn createShaderDataSet(self: *ResourceManager, set_handle: Gfx.ShaderData.SetHandle, layout_handle: Gfx.ShaderData.LayoutHandle) !void {
    if (self.shader_data_sets.contains(set_handle)) return error.ShaderDataSetAlreadyExists;
    const layout = self.getShaderDataLayout(layout_handle) orelse return error.ShaderDataLayoutNotFound;

    const set = try ShaderData.Set.create(self.allocator, &self.core_handles, layout_handle, layout);
    errdefer set.destroy(&self.core_handles);

    try self.shader_data_sets.put(self.allocator, set_handle, set);
}

pub fn getShaderDataSet(self: *const ResourceManager, set_handle: Gfx.ShaderData.SetHandle) ?*const ShaderData.Set {
    return self.shader_data_sets.getPtr(set_handle);
}

pub fn writeShaderData(self: *ResourceManager, set_handle: Gfx.ShaderData.SetHandle, writes: []const Gfx.ShaderData.Write) !void {
    const set = self.getShaderDataSet(set_handle) orelse return error.ShaderDataSetNotFound;
    const layout = self.getShaderDataLayout(set.layout_handle) orelse return error.ShaderDataLayoutNotFound;
    try ShaderData.writeSet(self.allocator, &self.core_handles, set, layout, writes, &self.buffers, &self.textures, &self.samplers);
}

pub fn destroyShaderDataSet(self: *ResourceManager, set_handle: Gfx.ShaderData.SetHandle) void {
    const set = if (self.shader_data_sets.fetchRemove(set_handle)) |kv| kv.value else {
        log.err("Trying to destroy non-existent shader data set: {f}", .{set_handle});
        return;
    };

    set.destroy(&self.core_handles);
}

pub fn getSwapchain(self: *ResourceManager, surface_handle: Gfx.SurfaceHandle) ?*Swapchain {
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

fn createBuffer(self: *ResourceManager, buffer_handle: BufferHandle, create_info: *const Buffer.CreateInfo) !void {
    if (self.buffers.contains(buffer_handle)) return error.BufferAlreadyExists;

    var buffer = try Buffer.create(&self.core_handles, create_info);
    errdefer buffer.destroy(&self.core_handles);

    if (create_info.memory_kind == .host_visible) {
        const mapped_memory = try buffer.memory.map(self.core_handles.device, 0, buffer.size);
        errdefer buffer.memory.unmap(self.core_handles.device);
        try self.host_visible_buffer_memory.put(self.allocator, buffer_handle, mapped_memory);
    }

    try self.buffers.put(self.allocator, buffer_handle, buffer);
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

    const shader_data_layouts = try self.allocator.alloc(vk.DescriptorSetLayout, desc.shader_data_layouts.len);
    defer self.allocator.free(shader_data_layouts);
    for (desc.shader_data_layouts, shader_data_layouts) |layout_handle, *out_layout| {
        const layout = self.getShaderDataLayout(layout_handle) orelse return error.ShaderDataLayoutNotFound;
        out_layout.* = layout.handle;
    }

    const pipeline = try Pipeline.createGraphics(self.allocator, self.core_handles.device, desc, shader_data_layouts, self.core_handles.vk_allocator);
    errdefer pipeline.destroy(self.allocator, self.core_handles.device, self.core_handles.vk_allocator);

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

    pipeline.destroy(self.allocator, self.core_handles.device, self.core_handles.vk_allocator);
}

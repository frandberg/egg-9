const std = @import("std");
const vk = @import("vulkan");

const common = @import("common.zig");
const Core = @import("Core.zig");
const Queue = @import("Queue.zig");
const Buffer = @import("Resources/Buffer.zig");
const Texture = @import("Resources/Texture.zig");
const engine = @import("engine");

const Gfx = engine.Graphics;

const max_batches_in_flight = 4;

allocator: std.mem.Allocator,
core_handles: Core.Handles,
cmd_pool: vk.CommandPool,
staging_buffer: StagingBuffer,

batch_slots: [max_batches_in_flight]BatchSlot,
current_batch_slot_index: ?usize = null,

const Self = @This();

pub fn init(allocator: std.mem.Allocator, core_handles: Core.Handles, staging_buffer_size: usize) !Self {
    var staging_buffer = try StagingBuffer.init(&core_handles, staging_buffer_size);
    errdefer staging_buffer.deinit(&core_handles);

    const cmd_pool = try core_handles.device.createCommandPool(&.{
        .queue_family_index = core_handles.graphics_queue.family_index,
        .flags = .{
            .transient_bit = true,
            .reset_command_buffer_bit = true,
        },
    }, core_handles.vk_allocator);
    errdefer core_handles.device.destroyCommandPool(cmd_pool, core_handles.vk_allocator);

    var cmd_buffers: [max_batches_in_flight]vk.CommandBuffer = undefined;
    try core_handles.device.allocateCommandBuffers(&.{
        .command_buffer_count = max_batches_in_flight,
        .command_pool = cmd_pool,
        .level = .primary,
    }, cmd_buffers[0..].ptr);

    var batch_slots: [max_batches_in_flight]BatchSlot = undefined;
    for (&batch_slots, cmd_buffers) |*slot, cmd_buffer| {
        slot.* = .{
            .cmd_buffer = vk.CommandBufferProxy.init(cmd_buffer, core_handles.device.wrapper),
        };
    }

    return .{
        .allocator = allocator,
        .core_handles = core_handles,
        .cmd_pool = cmd_pool,
        .staging_buffer = staging_buffer,
        .batch_slots = batch_slots,
        .current_batch_slot_index = null,
    };
}

pub fn deinit(self: *Self) void {
    for (&self.batch_slots) |*slot| {
        slot.submission_tracker.cancel();
        slot.submission_tracker.waitAndReset(self.core_handles.device, std.math.maxInt(u64)) catch {};
    }

    var cmd_buffers: [max_batches_in_flight]vk.CommandBuffer = undefined;
    for (self.batch_slots, &cmd_buffers) |slot, *cmd_buffer| {
        cmd_buffer.* = slot.cmd_buffer.handle;
    }

    self.core_handles.device.freeCommandBuffers(self.cmd_pool, cmd_buffers[0..]);
    self.core_handles.device.destroyCommandPool(self.cmd_pool, self.core_handles.vk_allocator);
    self.staging_buffer.deinit(&self.core_handles);
}

pub fn uploadBuffer(self: *Self, dst: *Buffer, dst_offset: u64, size: usize, reader: *std.Io.Reader) !void {
    if (size == 0) return;

    const size_u64: u64 = @intCast(size);
    if (dst_offset > dst.size or size_u64 > dst.size - dst_offset) return error.UploadOutOfBounds;
    if (!dst.supportsUsage(.transfer_dst)) return error.UsageNotSupported;

    const slot_index = try self.getBatchSlotIndex();
    const slot = &self.batch_slots[slot_index];
    const first_allocation = slot.staging_size == 0;

    const allocation = self.staging_buffer.allocate(size) catch |err| {
        if (first_allocation) {
            self.discardCurrentBatch() catch {};
        }
        return err;
    };
    var allocation_active = true;
    errdefer {
        if (allocation_active) {
            self.staging_buffer.rollback(allocation);
            if (first_allocation) {
                self.discardCurrentBatch() catch {};
            }
        }
    }

    var copies: [2]vk.BufferCopy = undefined;
    var copy_count: usize = 0;
    var copied: usize = 0;
    while (copied < allocation.size) {
        const src_offset = (allocation.offset + copied) % self.staging_buffer.mapped_memory.len;
        const chunk_size = @min(allocation.size - copied, self.staging_buffer.mapped_memory.len - src_offset);

        try reader.readSliceAll(self.staging_buffer.mapped_memory[src_offset..][0..chunk_size]);

        copies[copy_count] = .{
            .src_offset = @intCast(src_offset),
            .dst_offset = dst_offset + @as(u64, @intCast(copied)),
            .size = @intCast(chunk_size),
        };
        copy_count += 1;
        copied += chunk_size;
    }

    try dst.transition(slot.cmd_buffer, .transfer_dst);
    slot.cmd_buffer.copyBuffer(self.staging_buffer.buffer.handle, dst.handle, copies[0..copy_count]);
    if (dst.usage_set.binding) |binding| {
        try dst.transition(slot.cmd_buffer, .{ .binding = binding });
    }

    if (first_allocation) {
        slot.staging_offset = allocation.release_offset;
    }
    slot.staging_size += allocation.release_size;
    allocation_active = false;
}

pub fn uploadTexture(self: *Self, dst: *Texture, desc: Gfx.Texture.UploadDesc, reader: *std.Io.Reader) !void {
    if (desc.size.width == 0 or desc.size.height == 0) return error.InvalidTextureUploadSize;
    if (desc.size.width > dst.image.size.width or desc.size.height > dst.image.size.height) return error.UploadOutOfBounds;

    const texel_size = try Texture.texelSize(dst.format);
    const row_size = @as(usize, @intCast(desc.size.width)) * texel_size;
    const row_pitch = desc.bytes_per_row orelse row_size;
    if (row_pitch < row_size) return error.InvalidTextureRowPitch;
    if (row_pitch % texel_size != 0) return error.InvalidTextureRowPitch;

    const upload_size = row_pitch * @as(usize, @intCast(desc.size.height));
    if (upload_size == 0) return;

    const slot_index = try self.getBatchSlotIndex();
    const slot = &self.batch_slots[slot_index];
    const first_allocation = slot.staging_size == 0;

    const allocation = self.staging_buffer.allocateContiguous(upload_size) catch |err| {
        if (first_allocation) {
            self.discardCurrentBatch() catch {};
        }
        return err;
    };
    var allocation_active = true;
    errdefer {
        if (allocation_active) {
            self.staging_buffer.rollback(allocation);
            if (first_allocation) {
                self.discardCurrentBatch() catch {};
            }
        }
    }

    try reader.readSliceAll(self.staging_buffer.mapped_memory[allocation.offset..][0..allocation.size]);

    const region = vk.BufferImageCopy{
        .buffer_offset = @intCast(allocation.offset),
        .buffer_row_length = @intCast(row_pitch / texel_size),
        .buffer_image_height = 0,
        .image_subresource = .{
            .aspect_mask = .{ .color_bit = true },
            .mip_level = 0,
            .base_array_layer = 0,
            .layer_count = 1,
        },
        .image_offset = .{ .x = 0, .y = 0, .z = 0 },
        .image_extent = .{
            .width = desc.size.width,
            .height = desc.size.height,
            .depth = 1,
        },
    };

    dst.image.transition(slot.cmd_buffer, .transfer_dst);
    slot.cmd_buffer.copyBufferToImage(self.staging_buffer.buffer.handle, dst.image.handle, .transfer_dst_optimal, &.{region});
    dst.image.transition(slot.cmd_buffer, .shader_read);

    if (first_allocation) {
        slot.staging_offset = allocation.release_offset;
    }
    slot.staging_size += allocation.release_size;
    allocation_active = false;
}

pub fn flush(self: *Self, builder: *Queue.SubmissionBuilder) !void {
    const slot_index = self.current_batch_slot_index orelse return;
    const slot = &self.batch_slots[slot_index];

    if (slot.staging_size == 0) {
        self.current_batch_slot_index = null;
        slot.submission_tracker.resetIdle();
        try slot.cmd_buffer.resetCommandBuffer(.{});
        return;
    }

    try slot.cmd_buffer.endCommandBuffer();
    errdefer slot.submission_tracker.cancel();
    try builder.trackSubmission(&slot.submission_tracker);
    try builder.addCommandBuffer(slot.cmd_buffer.handle);

    self.current_batch_slot_index = null;
}

pub fn hasPendingBatch(self: *const Self) bool {
    return self.current_batch_slot_index != null;
}

fn retireCompleted(self: *Self) !void {
    for (&self.batch_slots, 0..) |*slot, i| {
        if (self.current_batch_slot_index == i) continue;
        if (slot.submission_tracker.isIdle()) continue;

        if (!(try slot.submission_tracker.retireIfComplete(self.core_handles.device))) continue;

        try slot.cmd_buffer.resetCommandBuffer(.{});
    }

    self.releaseCompletedStagingRanges();
}

fn getBatchSlotIndex(self: *Self) !usize {
    if (self.current_batch_slot_index) |slot_index| return slot_index;

    try self.retireCompleted();

    return self.beginBatch();
}

fn beginBatch(self: *Self) !usize {
    const slot_index = self.findAvailableBatchSlot() orelse return error.NoAvailableTransferBatchSlot;
    const slot = &self.batch_slots[slot_index];

    try slot.cmd_buffer.resetCommandBuffer(.{});
    try slot.submission_tracker.beginRecording();

    slot.staging_size = 0;
    slot.staging_offset = self.staging_buffer.head;

    errdefer slot.submission_tracker.cancel();

    try slot.cmd_buffer.beginCommandBuffer(&.{});
    self.current_batch_slot_index = slot_index;
    return slot_index;
}

fn discardCurrentBatch(self: *Self) !void {
    const slot_index = self.current_batch_slot_index orelse return;
    self.current_batch_slot_index = null;
    const slot = &self.batch_slots[slot_index];
    slot.submission_tracker.cancel();
    try slot.submission_tracker.waitAndReset(self.core_handles.device, 0);
    try slot.cmd_buffer.resetCommandBuffer(.{});
}

fn findAvailableBatchSlot(self: *const Self) ?usize {
    for (self.batch_slots, 0..) |slot, i| {
        if (self.current_batch_slot_index == i) continue;
        if (!slot.submission_tracker.isIdle()) continue;
        if (slot.staging_size != 0) continue;
        return i;
    }
    return null;
}

fn releaseCompletedStagingRanges(self: *Self) void {
    var progressed = true;
    while (progressed) {
        progressed = false;

        for (&self.batch_slots, 0..) |*slot, i| {
            if (slot.staging_size == 0) continue;
            if (self.current_batch_slot_index == i) continue;
            if (!slot.submission_tracker.isIdle()) continue;
            if (slot.staging_offset != self.staging_buffer.tail) continue;

            self.staging_buffer.release(slot.staging_offset, slot.staging_size);
            slot.staging_offset = 0;
            slot.staging_size = 0;
            progressed = true;
            break;
        }
    }
}

const BatchSlot = struct {
    cmd_buffer: vk.CommandBufferProxy,
    submission_tracker: Queue.SubmissionTracker = .{},
    staging_offset: usize = 0,
    staging_size: usize = 0,
};

const StagingBuffer = struct {
    buffer: Buffer,
    mapped_memory: []u8,
    head: usize = 0,
    tail: usize = 0,
    used: usize = 0,

    const Allocation = struct {
        offset: usize,
        size: usize,
        release_offset: usize,
        release_size: usize,
    };

    fn init(core_handles: *const Core.Handles, size: usize) !StagingBuffer {
        const buffer = try Buffer.create(core_handles, &.{
            .usage_set = .{ .transfer_src = true },
            .initial_usage = .transfer_src,
            .memory_kind = .host_visible,
            .size = size,
        });
        errdefer buffer.destroy(core_handles);

        const mapped_memory = try buffer.memory.map(core_handles.device, 0, size);
        errdefer buffer.memory.unmap(core_handles.device);

        return .{
            .buffer = buffer,
            .mapped_memory = mapped_memory,
            .head = 0,
            .tail = 0,
            .used = 0,
        };
    }

    fn deinit(self: *StagingBuffer, core_handles: *const Core.Handles) void {
        self.buffer.memory.unmap(core_handles.device);
        self.buffer.destroy(core_handles);
    }

    fn allocate(self: *StagingBuffer, size: usize) !Allocation {
        if (size > self.mapped_memory.len) return error.UploadTooLarge;
        if (self.availableCapacity() < size) return error.StagingRingFull;

        const offset = self.head;
        self.head = (self.head + size) % self.mapped_memory.len;
        self.used += size;

        return .{
            .offset = offset,
            .size = size,
            .release_offset = offset,
            .release_size = size,
        };
    }

    fn allocateContiguous(self: *StagingBuffer, size: usize) !Allocation {
        if (size > self.mapped_memory.len) return error.UploadTooLarge;
        if (self.availableCapacity() < size) return error.StagingRingFull;
        if (self.head + size <= self.mapped_memory.len) return try self.allocate(size);

        const padding = self.mapped_memory.len - self.head;
        if (self.availableCapacity() < padding + size) return error.StagingRingFull;

        const release_offset = self.head;
        self.head = 0;
        self.used += padding;

        const allocation = try self.allocate(size);
        return .{
            .offset = allocation.offset,
            .size = allocation.size,
            .release_offset = release_offset,
            .release_size = padding + allocation.size,
        };
    }

    fn release(self: *StagingBuffer, offset: usize, size: usize) void {
        std.debug.assert(offset == self.tail);
        std.debug.assert(size <= self.used);

        self.tail = (self.tail + size) % self.mapped_memory.len;
        self.used -= size;
    }

    fn rollback(self: *StagingBuffer, allocation: Allocation) void {
        std.debug.assert(allocation.release_size <= self.used);
        self.head = allocation.release_offset;
        self.used -= allocation.release_size;
    }

    fn availableCapacity(self: *const StagingBuffer) usize {
        return self.mapped_memory.len - self.used;
    }
};

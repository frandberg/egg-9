//! The upload side, apart from frames: writes into buffers and textures staged through host-visible
//! pages, recorded into a batch and submitted to the transfer queue on its own timeline
//! (`src/vulkan/CLAUDE.md`, uploads).

const std = @import("std");
const vk = @import("vulkan");
const vma = @import("vma");
const math = @import("math");
const utils = @import("utils");
const gpu_parts = @import("gpu_parts");

const device = @import("../device/device.zig");
const Queue = @import("../device/Queue.zig");
const Buffer = @import("../resources/Buffer.zig");
const Texture = @import("../resources/Texture.zig");
const core = @import("core");

const Gpu = core.Gpu;
const log = std.log.scoped(.vulkan);

/// Batches open or submitted and not yet retired; past this a write is
/// `error.TransferBatchSlotsFull`.
const max_batches_in_flight = 4;

allocator: std.mem.Allocator,
core_handles: device.Handles,
cmd_pool: vk.CommandPool,
staging_pool: StagingPool,

batch_slots: [max_batches_in_flight]BatchSlot,
current_batch_slot_index: ?usize = null,

const Self = @This();

pub const Config = struct {
    /// A staging page's size; a larger write gets a page of the next power-of-two multiple of it.
    default_page_size: usize = 16 * 1024 * 1024,
    /// Pages kept even when idle.
    min_resident_pages: usize = 1,
    /// Every page's bytes together. A single write larger than this is `error.UploadTooLarge`.
    max_resident_bytes: usize = 256 * 1024 * 1024,
};

/// What staging fails with: allocating staging memory, and an upload larger than the budget allows.
pub const StagingError = std.mem.Allocator.Error || vma.Error || error{ UploadTooLarge, StagingMemoryBudgetExceeded };

/// What `init` fails with: `StagingError`, and a configuration it cannot keep.
pub const InitError = StagingError || error{TransferConfigInvalid};

/// What `beginBufferWrite` refuses: `StagingError`, and an upload of nothing or past the buffer's end.
pub const BeginBufferWriteError = StagingError || error{ UploadEmpty, UploadOutOfBounds };

/// What `beginTextureWrite` refuses: `StagingError`, and what the texture cannot take
/// (`gpu_parts.texture_upload.layOut`).
pub const BeginTextureWriteError = StagingError || gpu_parts.texture_upload.LayOutError;

/// What ending a write fails with: out of memory, asking the queue, and every batch slot still on the
/// device (`error.TransferBatchSlotsFull` — the transfer queue that far behind, which only its
/// timing causes).
pub const EndWriteError = std.mem.Allocator.Error || vk.DeviceWrapper.GetSemaphoreCounterValueError || error{TransferBatchSlotsFull};

/// What `submit` fails with: ending the batch's command buffer and submitting it.
pub const SubmitError = std.mem.Allocator.Error || vk.DeviceWrapper.EndCommandBufferError || vk.DeviceWrapper.QueueSubmit2Error;

pub fn init(allocator: std.mem.Allocator, core_handles: device.Handles, config: Config) InitError!Self {
    var staging_pool = try StagingPool.init(allocator, &core_handles, config);
    errdefer staging_pool.deinit(allocator, &core_handles);

    const cmd_pool = try core_handles.device.createCommandPool(&.{
        .queue_family_index = core_handles.transfer_queue.family_index,
        .flags = .{
            .transient = true,
            .reset_command_buffer = true,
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
    var initialized_slots: usize = 0;
    errdefer {
        for (batch_slots[0..initialized_slots]) |*slot| {
            slot.submitted_pages.deinit(allocator);
        }
    }
    for (&batch_slots, cmd_buffers) |*slot, cmd_buffer| {
        slot.* = .{
            .cmd_buffer = vk.CommandBufferProxy.init(cmd_buffer, core_handles.device.wrapper),
        };
        initialized_slots += 1;
    }

    return .{
        .allocator = allocator,
        .core_handles = core_handles,
        .cmd_pool = cmd_pool,
        .staging_pool = staging_pool,
        .batch_slots = batch_slots,
        .current_batch_slot_index = null,
    };
}

pub fn deinit(self: *Self) void {
    for (&self.batch_slots) |*slot| {
        if (slot.ticket) |ticket| {
            ticket.wait(self.core_handles.device, std.math.maxInt(u64)) catch |err| {
                log.err("failed to wait for transfer batch before freeing its staging pages: {}", .{err});
            };
            slot.ticket = null;
        }
        slot.submitted_pages.deinit(self.allocator);
    }

    var cmd_buffers: [max_batches_in_flight]vk.CommandBuffer = undefined;
    for (self.batch_slots, &cmd_buffers) |slot, *cmd_buffer| {
        cmd_buffer.* = slot.cmd_buffer.handle;
    }

    self.core_handles.device.freeCommandBuffers(self.cmd_pool, cmd_buffers[0..]);
    self.core_handles.device.destroyCommandPool(self.cmd_pool, self.core_handles.vk_allocator);
    self.staging_pool.deinit(self.allocator, &self.core_handles);
}

pub fn beginBufferWrite(self: *Self, dst: *Buffer, dst_offset: u64, size: usize) BeginBufferWriteError!StagingAllocation {
    _ = try gpu_parts.writes.checkRange(dst_offset, size, @intCast(dst.size));
    utils.assert(dst.supportsUsage(.transfer_dst), "a staged write's buffer is no transfer destination", .{});

    return try self.allocateStaging(size, 1);
}

pub fn endBufferWrite(self: *Self, dst: *Buffer, dst_offset: u64, allocation: StagingAllocation) EndWriteError!void {
    const slot_index = try self.getBatchSlotIndex();
    const slot = &self.batch_slots[slot_index];

    const copy = vk.BufferCopy{
        .src_offset = @intCast(allocation.offset),
        .dst_offset = dst_offset,
        .size = @intCast(allocation.size),
    };

    const page = self.staging_pool.pagePtr(allocation.page_index);

    // Already staged into once: `transition` would no-op, so order this copy after the last one
    // explicitly. Without it two writes to the same buffer in one batch would race.
    if (dst.wasLastCopiedInto()) {
        dst.barrierBetweenTransfers(slot.cmd_buffer);
    } else {
        dst.transition(slot.cmd_buffer, .transfer_dst);
    }

    slot.cmd_buffer.copyBuffer(page.buffer.handle, dst.handle, &.{copy});

    // No transition back to the binding usage. A buffer has no layout, so the only thing such a
    // barrier could do is make the write available — which the timeline signal on this submission
    // already does, and which the frame's wait makes visible. Nor could it name the binding stage:
    // `index_input`/`vertex_attribute_input` do not exist on a transfer-only queue.
    //
    // `current_usage` stays `.transfer_dst` on purpose, which keeps the *source* side of any later
    // transfer-queue barrier legal too.
    try self.commitStaging(slot_index, allocation);
    slot.has_commands = true;
}

pub const TextureWrite = struct {
    allocation: StagingAllocation,
    /// Each level's place in `allocation`, level 0 first.
    layout: gpu_parts.texture_upload.Layout,
};

/// One staging allocation for every level a write fills, each level's offset a multiple of 4 as well
/// as of the texel: a buffer-to-image copy's `bufferOffset` must be both on a queue without graphics or
/// compute, which a dedicated transfer family is. Staging is shared with buffer writes of any size, so
/// an allocation that did not align would land a texture's rows wherever the last buffer write ended.
pub fn beginTextureWrite(self: *Self, dst: *Texture, desc: Gpu.Texture.UploadDesc) BeginTextureWriteError!TextureWrite {
    const layout = try gpu_parts.texture_upload.layOut(dst.image.size, dst.image.mip_levels, dst.format, desc, 4);
    return .{ .allocation = try self.allocateStaging(layout.size, layout.alignment), .layout = layout };
}

pub fn endTextureWrite(self: *Self, dst: *Texture, write: TextureWrite) EndWriteError!void {
    const slot_index = try self.getBatchSlotIndex();
    const slot = &self.batch_slots[slot_index];
    const allocation = write.allocation;
    var regions: [Gpu.Texture.max_levels]vk.BufferImageCopy = undefined;
    for (write.layout.levels.constSlice(), 0..) |level, index| {
        regions[index] = .{
            .buffer_offset = @intCast(allocation.offset + level.offset),
            .buffer_row_length = @intCast(level.row_pitch / write.layout.texel_size),
            .buffer_image_height = 0,
            .image_subresource = .{
                .aspect_mask = .{ .color = true },
                .mip_level = @intCast(index),
                .base_array_layer = 0,
                .layer_count = 1,
            },
            .image_offset = .{ .x = 0, .y = 0, .z = 0 },
            .image_extent = .{
                .width = level.size.width,
                .height = level.size.height,
                .depth = 1,
            },
        };
    }

    const page = self.staging_pool.pagePtr(allocation.page_index);
    // Every level at once: the image is transitioned whole (`Image.mip_levels`), so levels this write
    // does not fill keep whatever they held — nothing, for a texture never written below level 0.
    dst.image.transition(slot.cmd_buffer, .transfer_dst);
    slot.cmd_buffer.copyBufferToImage(page.buffer.handle, dst.image.handle, .transfer_dst_optimal, regions[0..write.layout.levels.len]);
    // Release-shaped: the layout must change, but `shader_read`'s stage belongs to the graphics
    // queue and cannot be named on this one.
    dst.image.release(slot.cmd_buffer, .shader_read);
    try self.commitStaging(slot_index, allocation);
    slot.has_commands = true;
}

pub fn cancelWrite(self: *Self, allocation: StagingAllocation) void {
    self.staging_pool.releaseActive(allocation);
    self.staging_pool.trimIdlePages(&self.core_handles);
}

/// Submit the open batch to the transfer queue, if there is one with work in it.
///
/// Uploads are *not* scheduled by frames: this goes straight to the transfer queue on its own
/// timeline, so a load never waits for a frame and a frame never waits for a load. What ties the
/// two together is `Queue.queryCompletedValue` — see `Queue.pendingValue`.
pub fn submit(self: *Self, queue: *Queue) SubmitError!void {
    const slot_index = self.current_batch_slot_index orelse return;
    const slot = &self.batch_slots[slot_index];

    if (slot.submitted_pages.items.len == 0 or !slot.has_commands) {
        self.current_batch_slot_index = null;
        self.releaseBatchPages(slot_index);
        slot.ticket = null;
        try slot.cmd_buffer.resetCommandBuffer(.{});
        return;
    }

    try slot.cmd_buffer.endCommandBuffer();

    // One command buffer, nothing to wait on: an upload batch depends on no other GPU work.
    slot.ticket = try queue.submit(self.allocator, .{
        .command_buffers = &.{slot.cmd_buffer.handle},
    });

    self.current_batch_slot_index = null;
}

pub fn hasPendingBatch(self: *const Self) bool {
    return self.current_batch_slot_index != null;
}

fn retireCompleted(self: *Self) !void {
    var retired_any = false;
    for (&self.batch_slots, 0..) |*slot, i| {
        if (self.current_batch_slot_index == i) continue;
        const ticket = slot.ticket orelse continue;

        if (try ticket.isBlocking(self.core_handles.device)) continue;
        slot.ticket = null;

        try slot.cmd_buffer.resetCommandBuffer(.{});
        self.releaseBatchPages(i);
        retired_any = true;
    }

    if (retired_any) {
        self.staging_pool.trimIdlePages(&self.core_handles);
    }
}

fn getBatchSlotIndex(self: *Self) !usize {
    if (self.current_batch_slot_index) |slot_index| return slot_index;

    try self.retireCompleted();

    return self.beginBatch();
}

fn beginBatch(self: *Self) !usize {
    const slot_index = self.findAvailableBatchSlot() orelse return error.TransferBatchSlotsFull;
    const slot = &self.batch_slots[slot_index];

    try slot.cmd_buffer.resetCommandBuffer(.{});
    slot.ticket = null;
    slot.has_commands = false;

    try slot.cmd_buffer.beginCommandBuffer(&.{});
    self.current_batch_slot_index = slot_index;
    return slot_index;
}

fn findAvailableBatchSlot(self: *const Self) ?usize {
    for (self.batch_slots, 0..) |slot, i| {
        if (self.current_batch_slot_index == i) continue;
        if (slot.ticket != null) continue;
        if (slot.submitted_pages.items.len != 0) continue;
        return i;
    }
    return null;
}

fn allocateStaging(self: *Self, size: usize, alignment: usize) !StagingAllocation {
    return self.staging_pool.allocate(self.allocator, &self.core_handles, size, alignment) catch |err| switch (err) {
        error.StagingMemoryBudgetExceeded => retry: {
            try self.retireCompleted();
            break :retry try self.staging_pool.allocate(self.allocator, &self.core_handles, size, alignment);
        },
        else => return err,
    };
}

fn commitStaging(self: *Self, slot_index: usize, allocation: StagingAllocation) !void {
    self.staging_pool.commit(allocation);
    errdefer self.staging_pool.uncommit(allocation);
    const slot = &self.batch_slots[slot_index];
    try slot.submitted_pages.append(self.allocator, allocation.page_index);
}

fn releaseBatchPages(self: *Self, slot_index: usize) void {
    const slot = &self.batch_slots[slot_index];
    for (slot.submitted_pages.items) |page_index| {
        self.staging_pool.releaseSubmitted(page_index);
    }
    slot.submitted_pages.clearRetainingCapacity();
    slot.has_commands = false;
}

const BatchSlot = struct {
    cmd_buffer: vk.CommandBufferProxy,
    /// Set once the batch is submitted; cleared when the GPU has finished with it. `null` means the
    /// slot is free.
    ticket: ?Queue.SubmissionTicket = null,
    submitted_pages: std.ArrayList(u32) = .empty,
    has_commands: bool = false,
};

pub const StagingAllocation = struct {
    page_index: u32,
    offset: usize,
    size: usize,
    bytes: []u8,
};

const StagingPool = struct {
    pages: std.ArrayList(?StagingPage) = .empty,
    config: Config,
    resident_bytes: usize = 0,
    resident_page_count: usize = 0,

    fn init(allocator: std.mem.Allocator, core_handles: *const device.Handles, config: Config) !StagingPool {
        try validateConfig(config);

        var pool = StagingPool{
            .config = config,
        };
        errdefer pool.deinit(allocator, core_handles);

        for (0..config.min_resident_pages) |_| {
            _ = try pool.createPage(allocator, core_handles, config.default_page_size);
        }

        return pool;
    }

    fn deinit(self: *StagingPool, allocator: std.mem.Allocator, core_handles: *const device.Handles) void {
        for (self.pages.items) |*maybe_page| {
            if (maybe_page.*) |*page| {
                page.deinit(core_handles);
                maybe_page.* = null;
            }
        }
        self.pages.deinit(allocator);
        self.* = undefined;
    }

    /// `size` bytes at an offset that is a multiple of `alignment` within its page — a page's own
    /// start is aligned far beyond any texel.
    fn allocate(self: *StagingPool, allocator: std.mem.Allocator, core_handles: *const device.Handles, size: usize, alignment: usize) !StagingAllocation {
        // Every write is refused empty before it stages (`gpu_parts.writes.checkRange`, `texture_upload`).
        std.debug.assert(size > 0);
        if (size > self.config.max_resident_bytes) return error.UploadTooLarge;

        if (self.findWritablePage(size, alignment)) |page_index| {
            return self.allocateFromPage(page_index, size, alignment);
        }

        const page_index = try self.createPage(allocator, core_handles, computePageSize(self.config, size));
        return self.allocateFromPage(page_index, size, alignment);
    }

    fn commit(self: *StagingPool, allocation: StagingAllocation) void {
        const page = self.pagePtr(allocation.page_index);
        const active_count = page.active_ref_count.fetchSub(1, .release);
        std.debug.assert(active_count > 0);
        _ = page.submitted_ref_count.fetchAdd(1, .monotonic);
    }

    fn uncommit(self: *StagingPool, allocation: StagingAllocation) void {
        const page = self.pagePtr(allocation.page_index);
        const submitted_count = page.submitted_ref_count.fetchSub(1, .release);
        std.debug.assert(submitted_count > 0);
        _ = page.active_ref_count.fetchAdd(1, .monotonic);
    }

    fn releaseActive(self: *StagingPool, allocation: StagingAllocation) void {
        const page = self.pagePtr(allocation.page_index);
        const active_count = page.active_ref_count.fetchSub(1, .release);
        std.debug.assert(active_count > 0);
        self.resetPageIfUnused(page);
    }

    fn releaseSubmitted(self: *StagingPool, page_index: u32) void {
        const page = self.pagePtr(page_index);
        const submitted_count = page.submitted_ref_count.fetchSub(1, .release);
        std.debug.assert(submitted_count > 0);
        self.resetPageIfUnused(page);
    }

    fn trimIdlePages(self: *StagingPool, core_handles: *const device.Handles) void {
        self.trimIdlePagesMatching(core_handles, true);
        self.trimIdlePagesMatching(core_handles, false);
    }

    fn trimIdlePagesMatching(self: *StagingPool, core_handles: *const device.Handles, oversized_only: bool) void {
        if (self.resident_page_count <= self.config.min_resident_pages) return;

        for (self.pages.items) |*maybe_page| {
            if (self.resident_page_count <= self.config.min_resident_pages) return;

            const page = if (maybe_page.*) |*page| page else continue;
            if (!page.isUnused()) continue;
            if (oversized_only and page.capacity <= self.config.default_page_size) continue;

            self.resident_bytes -= page.capacity;
            self.resident_page_count -= 1;
            page.deinit(core_handles);
            maybe_page.* = null;
        }
    }

    fn allocateFromPage(self: *StagingPool, page_index: u32, size: usize, alignment: usize) StagingAllocation {
        const page = self.pagePtr(page_index);
        const offset = std.mem.alignForward(usize, page.used, alignment);
        std.debug.assert(offset + size <= page.capacity);
        page.used = offset + size;
        _ = page.active_ref_count.fetchAdd(1, .monotonic);

        return .{
            .page_index = page_index,
            .offset = offset,
            .size = size,
            .bytes = page.mapped_memory[offset..][0..size],
        };
    }

    fn findWritablePage(self: *StagingPool, size: usize, alignment: usize) ?u32 {
        for (self.pages.items, 0..) |*maybe_page, i| {
            const page = if (maybe_page.*) |*page| page else continue;
            const offset = std.mem.alignForward(usize, page.used, alignment);
            if (offset <= page.capacity and page.capacity - offset >= size) return @intCast(i);
        }
        return null;
    }

    fn resetPageIfUnused(_: *StagingPool, page: *StagingPage) void {
        if (!page.isUnused()) return;
        page.used = 0;
    }

    fn createPage(self: *StagingPool, allocator: std.mem.Allocator, core_handles: *const device.Handles, size: usize) !u32 {
        if (size > self.config.max_resident_bytes) return error.UploadTooLarge;
        if (self.config.max_resident_bytes - self.resident_bytes < size) return error.StagingMemoryBudgetExceeded;

        var page = try StagingPage.init(core_handles, size);
        errdefer page.deinit(core_handles);

        if (self.findEmptyPageSlot()) |index| {
            self.pages.items[index] = page;
            self.resident_bytes += size;
            self.resident_page_count += 1;
            return @intCast(index);
        }

        const index: u32 = @intCast(self.pages.items.len);
        try self.pages.append(allocator, page);
        self.resident_bytes += size;
        self.resident_page_count += 1;
        return index;
    }

    fn findEmptyPageSlot(self: *const StagingPool) ?usize {
        for (self.pages.items, 0..) |maybe_page, i| {
            if (maybe_page == null) return i;
        }
        return null;
    }

    fn pagePtr(self: *StagingPool, index: u32) *StagingPage {
        const page_index: usize = index;
        if (self.pages.items[page_index]) |*page| return page;
        unreachable;
    }
};

const StagingPage = struct {
    buffer: Buffer,
    mapped_memory: []u8,
    used: usize = 0,
    capacity: usize,
    active_ref_count: std.atomic.Value(u32) = .init(0),
    submitted_ref_count: std.atomic.Value(u32) = .init(0),

    fn init(core_handles: *const device.Handles, size: usize) !StagingPage {
        const buffer = try Buffer.create(core_handles, &.{
            .usage_set = .{ .transfer_src = true },
            .initial_usage = .transfer_src,
            .memory_kind = .host_visible,
            .size = @intCast(size),
        });
        errdefer buffer.destroy(core_handles);

        // `.host_visible` buffers come back already mapped for their lifetime.
        const mapped_memory = buffer.mapped_data.?;

        return .{
            .buffer = buffer,
            .mapped_memory = mapped_memory,
            .used = 0,
            .capacity = size,
            .active_ref_count = .init(0),
            .submitted_ref_count = .init(0),
        };
    }

    fn deinit(self: *StagingPage, core_handles: *const device.Handles) void {
        self.buffer.destroy(core_handles);
    }

    fn isUnused(self: *const StagingPage) bool {
        return self.active_ref_count.load(.acquire) == 0 and self.submitted_ref_count.load(.acquire) == 0;
    }
};

fn validateConfig(config: Config) !void {
    if (config.default_page_size == 0) return error.TransferConfigInvalid;
    if (config.min_resident_pages == 0) return error.TransferConfigInvalid;
    if (config.max_resident_bytes < config.default_page_size) return error.TransferConfigInvalid;
    if (config.min_resident_pages > config.max_resident_bytes / config.default_page_size) return error.TransferConfigInvalid;
}

fn computePageSize(config: Config, size: usize) usize {
    var page_size = config.default_page_size;
    while (page_size < size) {
        if (page_size > std.math.maxInt(usize) / 2) return size;
        page_size *= 2;
    }
    return page_size;
}

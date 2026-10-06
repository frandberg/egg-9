const std = @import("std");
const vk = @import("vulkan");

const core = @import("core.zig");
const Queue = @import("Queue.zig");
const Buffer = @import("Resources/Buffer.zig");
const Texture = @import("Resources/Texture.zig");
const engine_core = @import("core");

const Gfx = engine_core.Graphics;

const max_batches_in_flight = 4;

allocator: std.mem.Allocator,
core_handles: core.Handles,
cmd_pool: vk.CommandPool,
staging_pool: StagingPool,

batch_slots: [max_batches_in_flight]BatchSlot,
current_batch_slot_index: ?usize = null,

const Self = @This();

pub const Config = struct {
    default_page_size: usize = 16 * 1024 * 1024,
    min_resident_pages: usize = 1,
    max_resident_bytes: usize = 256 * 1024 * 1024,
};

pub fn init(allocator: std.mem.Allocator, core_handles: core.Handles, config: Config) !Self {
    var staging_pool = try StagingPool.init(allocator, &core_handles, config);
    errdefer staging_pool.deinit(allocator, &core_handles);

    const cmd_pool = try core_handles.device.createCommandPool(&.{
        .queue_family_index = core_handles.transfer_queue.family_index,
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
            ticket.wait(self.core_handles.device, std.math.maxInt(u64)) catch {};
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

pub fn uploadBuffer(self: *Self, dst: *Buffer, dst_offset: u64, size: usize, reader: *std.Io.Reader) !void {
    if (size == 0) return;

    const allocation = try self.beginBufferWrite(dst, dst_offset, size);
    errdefer self.cancelWrite(allocation);
    try reader.readSliceAll(allocation.bytes);
    try self.endBufferWrite(dst, dst_offset, allocation);
}

pub fn beginBufferWrite(self: *Self, dst: *Buffer, dst_offset: u64, size: usize) !StagingAllocation {
    if (size == 0) return error.EmptyUpload;

    const size_u64: u64 = @intCast(size);
    if (dst_offset > dst.size or size_u64 > dst.size - dst_offset) return error.UploadOutOfBounds;
    if (!dst.supportsUsage(.transfer_dst)) return error.UsageNotSupported;

    return try self.allocateStaging(size);
}

pub fn endBufferWrite(self: *Self, dst: *Buffer, dst_offset: u64, allocation: StagingAllocation) !void {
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
    if (dst.currentUsageIsTransferDst()) {
        dst.barrierBetweenTransfers(slot.cmd_buffer);
    } else {
        try dst.transition(slot.cmd_buffer, .transfer_dst);
    }

    slot.cmd_buffer.copyBuffer(page.buffer.handle, dst.handle, &.{copy});

    // No transition back to the binding usage. A buffer has no layout, so the only thing such a
    // barrier could do is make the write available — which the timeline signal on this submission
    // already does, and which the frame's wait makes visible. Naming the binding stage here was an
    // artifact of copies and draws sharing one submission: `index_input`/`vertex_attribute_input`
    // do not exist on a transfer-only queue at all.
    //
    // `current_usage` deliberately stays `.transfer_dst`, which keeps the *source* side of any
    // later transfer-queue barrier legal too.
    try self.commitStaging(slot_index, allocation);
    slot.has_commands = true;
}

pub fn uploadTexture(self: *Self, dst: *Texture, desc: Gfx.Texture.UploadDesc, reader: *std.Io.Reader) !void {
    if (desc.size.width == 0 or desc.size.height == 0) return error.InvalidTextureUploadSize;

    const write = try self.beginTextureWrite(dst, desc);
    errdefer self.cancelWrite(write.allocation);

    try reader.readSliceAll(write.allocation.bytes);
    try self.endTextureWrite(dst, write);
}

pub const TextureWrite = struct {
    allocation: StagingAllocation,
    size: Gfx.Texture.UploadDesc,
    row_pitch: usize,
    texel_size: usize,
};

pub fn beginTextureWrite(self: *Self, dst: *Texture, desc: Gfx.Texture.UploadDesc) !TextureWrite {
    if (desc.size.width == 0 or desc.size.height == 0) return error.InvalidTextureUploadSize;
    if (desc.size.width > dst.image.size.width or desc.size.height > dst.image.size.height) return error.UploadOutOfBounds;

    const texel_size = try Texture.texelSize(dst.format);
    const row_size = @as(usize, @intCast(desc.size.width)) * texel_size;
    const row_pitch = desc.bytes_per_row orelse row_size;
    if (row_pitch < row_size) return error.InvalidTextureRowPitch;
    if (row_pitch % texel_size != 0) return error.InvalidTextureRowPitch;

    const upload_size = row_pitch * @as(usize, @intCast(desc.size.height));
    if (upload_size == 0) return error.EmptyUpload;

    return .{
        .allocation = try self.allocateStaging(upload_size),
        .size = .{ .size = desc.size, .bytes_per_row = desc.bytes_per_row },
        .row_pitch = row_pitch,
        .texel_size = texel_size,
    };
}

pub fn endTextureWrite(self: *Self, dst: *Texture, write: TextureWrite) !void {
    const slot_index = try self.getBatchSlotIndex();
    const slot = &self.batch_slots[slot_index];
    const allocation = write.allocation;
    const region = vk.BufferImageCopy{
        .buffer_offset = @intCast(allocation.offset),
        .buffer_row_length = @intCast(write.row_pitch / write.texel_size),
        .buffer_image_height = 0,
        .image_subresource = .{
            .aspect_mask = .{ .color_bit = true },
            .mip_level = 0,
            .base_array_layer = 0,
            .layer_count = 1,
        },
        .image_offset = .{ .x = 0, .y = 0, .z = 0 },
        .image_extent = .{
            .width = write.size.size.width,
            .height = write.size.size.height,
            .depth = 1,
        },
    };

    const page = self.staging_pool.pagePtr(allocation.page_index);
    dst.image.transition(slot.cmd_buffer, .transfer_dst);
    slot.cmd_buffer.copyBufferToImage(page.buffer.handle, dst.image.handle, .transfer_dst_optimal, &.{region});
    // Release-shaped: the layout must change, but `shader_read`'s stage belongs to the graphics
    // queue and cannot be named on this one.
    dst.image.release(slot.cmd_buffer, .shader_read);
    try self.commitStaging(slot_index, allocation);
    slot.has_commands = true;
}

pub fn cancelWrite(self: *Self, allocation: StagingAllocation) void {
    self.staging_pool.releaseActive(allocation);
    self.staging_pool.trimIdlePages(self.allocator, &self.core_handles);
}

/// Submit the open batch to the transfer queue, if there is one with work in it.
///
/// Uploads are *not* scheduled by frames: this goes straight to the transfer queue on its own
/// timeline, so a load never waits for a frame and a frame never waits for a load. What ties the
/// two together is `Queue.completedValue` — see `Queue.pendingValue`.
pub fn submit(self: *Self, queue: *Queue) !void {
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

/// The timeline value that will cover everything staged so far.
///
/// Callers record this against a resource at upload time and later compare it with the transfer
/// queue's completed value to decide whether the resource is resident. It is the next value the
/// queue will signal, so it names a batch before that batch has been submitted.
pub fn pendingTicket(self: *const Self, queue: *const Queue) u64 {
    _ = self;
    return queue.pendingValue();
}

/// True when the open batch has work waiting to be submitted.
pub fn hasPendingWork(self: *const Self) bool {
    const slot_index = self.current_batch_slot_index orelse return false;
    return self.batch_slots[slot_index].has_commands;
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
        self.staging_pool.trimIdlePages(self.allocator, &self.core_handles);
    }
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
    slot.ticket = null;
    slot.has_commands = false;

    try slot.cmd_buffer.beginCommandBuffer(&.{});
    self.current_batch_slot_index = slot_index;
    return slot_index;
}

fn discardCurrentBatch(self: *Self) !void {
    const slot_index = self.current_batch_slot_index orelse return;
    self.current_batch_slot_index = null;
    const slot = &self.batch_slots[slot_index];
    slot.ticket = null;
    try slot.cmd_buffer.resetCommandBuffer(.{});
    self.releaseBatchPages(slot_index);
    self.staging_pool.trimIdlePages(self.allocator, &self.core_handles);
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

fn allocateStaging(self: *Self, size: usize) !StagingAllocation {
    return self.staging_pool.allocate(self.allocator, &self.core_handles, size) catch |err| switch (err) {
        error.StagingMemoryBudgetExceeded => retry: {
            try self.retireCompleted();
            break :retry try self.staging_pool.allocate(self.allocator, &self.core_handles, size);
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

    fn init(allocator: std.mem.Allocator, core_handles: *const core.Handles, config: Config) !StagingPool {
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

    fn deinit(self: *StagingPool, allocator: std.mem.Allocator, core_handles: *const core.Handles) void {
        for (self.pages.items) |*maybe_page| {
            if (maybe_page.*) |*page| {
                page.deinit(core_handles);
                maybe_page.* = null;
            }
        }
        self.pages.deinit(allocator);
        self.* = undefined;
    }

    fn allocate(self: *StagingPool, allocator: std.mem.Allocator, core_handles: *const core.Handles, size: usize) !StagingAllocation {
        if (size == 0) return error.EmptyUpload;
        if (size > self.config.max_resident_bytes) return error.UploadTooLarge;

        if (self.findWritablePage(size)) |page_index| {
            return self.allocateFromPage(page_index, size);
        }

        const page_index = try self.createPage(allocator, core_handles, pageSizeFor(self.config, size));
        return self.allocateFromPage(page_index, size);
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

    fn trimIdlePages(self: *StagingPool, allocator: std.mem.Allocator, core_handles: *const core.Handles) void {
        _ = allocator;
        self.trimIdlePagesMatching(core_handles, true);
        self.trimIdlePagesMatching(core_handles, false);
    }

    fn trimIdlePagesMatching(self: *StagingPool, core_handles: *const core.Handles, oversized_only: bool) void {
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

    fn allocateFromPage(self: *StagingPool, page_index: u32, size: usize) StagingAllocation {
        const page = self.pagePtr(page_index);
        std.debug.assert(page.used + size <= page.capacity);

        const offset = page.used;
        page.used += size;
        _ = page.active_ref_count.fetchAdd(1, .monotonic);

        return .{
            .page_index = page_index,
            .offset = offset,
            .size = size,
            .bytes = page.mapped_memory[offset..][0..size],
        };
    }

    fn findWritablePage(self: *StagingPool, size: usize) ?u32 {
        for (self.pages.items, 0..) |*maybe_page, i| {
            const page = if (maybe_page.*) |*page| page else continue;
            if (page.remainingCapacity() >= size) return @intCast(i);
        }
        return null;
    }

    fn resetPageIfUnused(_: *StagingPool, page: *StagingPage) void {
        if (!page.isUnused()) return;
        page.used = 0;
    }

    fn createPage(self: *StagingPool, allocator: std.mem.Allocator, core_handles: *const core.Handles, size: usize) !u32 {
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

    fn init(core_handles: *const core.Handles, size: usize) !StagingPage {
        const buffer = try Buffer.create(core_handles, &.{
            .usage_set = .{ .transfer_src = true },
            .initial_usage = .transfer_src,
            .memory_kind = .host_visible,
            .size = @intCast(size),
        });
        errdefer buffer.destroy(core_handles);

        // `.host_visible` buffers come back already mapped for their lifetime.
        const mapped_memory = buffer.mapped_data orelse return error.StagingBufferNotMapped;

        return .{
            .buffer = buffer,
            .mapped_memory = mapped_memory,
            .used = 0,
            .capacity = size,
            .active_ref_count = .init(0),
            .submitted_ref_count = .init(0),
        };
    }

    fn deinit(self: *StagingPage, core_handles: *const core.Handles) void {
        self.buffer.destroy(core_handles);
    }

    fn remainingCapacity(self: *const StagingPage) usize {
        return self.capacity - self.used;
    }

    fn isUnused(self: *const StagingPage) bool {
        return self.active_ref_count.load(.acquire) == 0 and self.submitted_ref_count.load(.acquire) == 0;
    }
};

fn validateConfig(config: Config) !void {
    if (config.default_page_size == 0) return error.InvalidTransferConfig;
    if (config.min_resident_pages == 0) return error.InvalidTransferConfig;
    if (config.max_resident_bytes < config.default_page_size) return error.InvalidTransferConfig;
    if (config.min_resident_pages > config.max_resident_bytes / config.default_page_size) return error.InvalidTransferConfig;
}

fn pageSizeFor(config: Config, size: usize) usize {
    var page_size = config.default_page_size;
    while (page_size < size) {
        if (page_size > std.math.maxInt(usize) / 2) return size;
        page_size *= 2;
    }
    return page_size;
}

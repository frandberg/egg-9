//! The upload side, apart from frames: writes into private buffers and textures staged through
//! shared buffers, encoded into one blit batch and committed to the transfer queue on its own timeline
//! (`src/metal/CLAUDE.md`, uploads).

const std = @import("std");
const darwin = @import("darwin");
const math = @import("math");
const core = @import("core");
const gpu_parts = @import("gpu_parts");
const Queue = @import("../device/Queue.zig");

const metal = darwin.metal;
const objc = darwin.objc;
const Gpu = core.Gpu;

const TransferContext = @This();

allocator: std.mem.Allocator,
device: *metal.Device,
config: Config,
/// The batch writes are encoded into until it is committed, opened by the first write after a commit.
batch: ?Batch = null,
/// Committed batches whose staging is kept until the transfer queue passes their value.
in_flight: std.ArrayList(Committed) = .empty,
/// Every staging buffer's bytes, open, in the batch or in flight.
resident_bytes: usize = 0,

pub const Config = struct {
    /// Every staging buffer's bytes together. A single write larger than this is
    /// `error.UploadTooLarge`.
    max_resident_bytes: usize = 256 * 1024 * 1024,
};

const Batch = struct {
    command_buffer: *metal.CommandBuffer,
    encoder: *metal.BlitCommandEncoder,
    staging: std.ArrayList(*metal.Buffer) = .empty,
};

const Committed = struct {
    value: u64,
    staging: std.ArrayList(*metal.Buffer),
};

/// A write's staging: a shared buffer the caller fills, copied from when the write ends.
pub const Staging = struct {
    buffer: *metal.Buffer,
    bytes: []u8,
};

/// What staging fails with: an upload larger than the budget allows, or than it has left, and memory.
pub const StagingError = std.mem.Allocator.Error || error{ UploadTooLarge, StagingMemoryBudgetExceeded, OutOfDeviceMemory };

/// What `beginTextureWrite` refuses beyond staging: what the texture cannot take
/// (`gpu_parts.texture_upload.layOut`).
pub const BeginTextureWriteError = StagingError || gpu_parts.texture_upload.LayOutError;

/// What ending a write fails with: out of memory, and no command buffer to encode into.
pub const EndWriteError = std.mem.Allocator.Error || error{OutOfDeviceMemory};

pub fn init(allocator: std.mem.Allocator, device: *metal.Device, config: Config) TransferContext {
    return .{ .allocator = allocator, .device = device, .config = config };
}

/// The transfer queue is idle by now: everything committed has run.
pub fn deinit(self: *TransferContext) void {
    if (self.batch) |*batch| {
        batch.encoder.endEncoding();
        batch.encoder.release();
        batch.command_buffer.release();
        releaseAll(&batch.staging, self.allocator);
    }
    for (self.in_flight.items) |*committed| releaseAll(&committed.staging, self.allocator);
    self.in_flight.deinit(self.allocator);
}

/// Staging for `size` bytes. Frees the staging of batches the queue has finished first, so the budget
/// counts only what may still be read.
pub fn allocateStaging(self: *TransferContext, queue: *const Queue, size: usize) StagingError!Staging {
    if (size > self.config.max_resident_bytes) return error.UploadTooLarge;
    self.retireCompleted(queue);
    if (self.config.max_resident_bytes - self.resident_bytes < size) return error.StagingMemoryBudgetExceeded;
    const buffer = self.device.newBufferWithLengthOptions(size, .{}) orelse return error.OutOfDeviceMemory;
    const contents: [*]u8 = @ptrCast(buffer.contents());
    self.resident_bytes += size;
    return .{ .buffer = buffer, .bytes = contents[0..size] };
}

/// Staging a write never ended.
pub fn cancelWrite(self: *TransferContext, staging: Staging) void {
    self.resident_bytes -= staging.bytes.len;
    staging.buffer.release();
}

/// Copy `staging` into `dst` at `dst_offset`, in the batch open on `queue`.
pub fn endBufferWrite(self: *TransferContext, queue: *Queue, dst: *metal.Buffer, dst_offset: u64, staging: Staging) EndWriteError!void {
    const batch = try self.openBatch(queue);
    try batch.staging.ensureUnusedCapacity(self.allocator, 1);
    batch.encoder.copyFromBufferSourceOffsetToBufferDestinationOffsetSize(staging.buffer, 0, dst, @intCast(dst_offset), staging.bytes.len);
    batch.staging.appendAssumeCapacity(staging.buffer);
}

pub const TextureWrite = struct {
    staging: Staging,
    /// Each level's place in `staging`, level 0 first.
    layout: gpu_parts.texture_upload.Layout,
};

/// Staging for every level a write fills, each level's rows as the caller lays them out and its offset
/// a whole number of texels, as a copy's source offset is.
pub fn beginTextureWrite(self: *TransferContext, queue: *const Queue, texture_size: math.Size2Du, mip_levels: u32, texture_format: Gpu.Format.Color, desc: Gpu.Texture.UploadDesc) BeginTextureWriteError!TextureWrite {
    const layout = try gpu_parts.texture_upload.layOut(texture_size, mip_levels, texture_format, desc, 1);
    return .{ .staging = try self.allocateStaging(queue, layout.size), .layout = layout };
}

/// Copy every level of `write` into `dst`, in the batch open on `queue`.
pub fn endTextureWrite(self: *TransferContext, queue: *Queue, dst: *metal.Texture, write: TextureWrite) EndWriteError!void {
    const batch = try self.openBatch(queue);
    try batch.staging.ensureUnusedCapacity(self.allocator, 1);
    for (write.layout.levels.constSlice(), 0..) |level, index| {
        batch.encoder.copyFromBufferSourceOffsetSourceBytesPerRowSourceBytesPerImageSourceSizeToTextureDestinationSliceDestinationLevelDestinationOrigin(
            write.staging.buffer,
            level.offset,
            level.row_pitch,
            level.row_pitch * level.rows,
            // In texels: a BC level's edge short of a whole block is copied as the level's size.
            .{ .width = level.size.width, .height = level.size.height, .depth = 1 },
            dst,
            0,
            index,
            .{ .x = 0, .y = 0, .z = 0 },
        );
    }
    batch.staging.appendAssumeCapacity(write.staging.buffer);
}

/// Commit the open batch to `queue`, signaling its next value: what `pendingValue` named while the
/// batch was open.
pub fn submit(self: *TransferContext, queue: *Queue) std.mem.Allocator.Error!void {
    const batch = &(self.batch orelse return);
    try self.in_flight.ensureUnusedCapacity(self.allocator, 1);
    batch.encoder.endEncoding();
    const value = queue.signalNext(batch.command_buffer);
    batch.command_buffer.commit();
    batch.encoder.release();
    batch.command_buffer.release();
    self.in_flight.appendAssumeCapacity(.{ .value = value, .staging = batch.staging });
    self.batch = null;
}

pub fn hasPendingBatch(self: *const TransferContext) bool {
    return self.batch != null;
}

/// The batch writes are encoded into, opened on `queue` if none is.
fn openBatch(self: *TransferContext, queue: *Queue) error{OutOfDeviceMemory}!*Batch {
    if (self.batch) |*batch| return batch;
    // The command buffer and its encoder come back autoreleased: kept past the pool by a retain each.
    const pool = objc.autoreleasePoolPush();
    defer objc.autoreleasePoolPop(pool);
    const command_buffer = objc.retainObject(queue.queue.commandBuffer() orelse return error.OutOfDeviceMemory);
    errdefer command_buffer.release();
    const encoder = objc.retainObject(command_buffer.blitCommandEncoder() orelse return error.OutOfDeviceMemory);
    self.batch = .{ .command_buffer = command_buffer, .encoder = encoder };
    return &self.batch.?;
}

fn retireCompleted(self: *TransferContext, queue: *const Queue) void {
    const completed = queue.completedValue();
    var kept: usize = 0;
    for (self.in_flight.items) |*committed| {
        if (committed.value <= completed) {
            for (committed.staging.items) |buffer| self.resident_bytes -= buffer.length();
            releaseAll(&committed.staging, self.allocator);
        } else {
            self.in_flight.items[kept] = committed.*;
            kept += 1;
        }
    }
    self.in_flight.shrinkRetainingCapacity(kept);
}

fn releaseAll(buffers: *std.ArrayList(*metal.Buffer), allocator: std.mem.Allocator) void {
    for (buffers.items) |buffer| buffer.release();
    buffers.deinit(allocator);
}

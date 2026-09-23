const std = @import("std");
const vk = @import("vulkan");

const utils = @import("utils");
const engine_core = @import("core");
const core = @import("../core.zig");
const vma = @import("vma");
const common = @import("../common.zig");
const memory_usage = @import("memory_usage.zig");

const Gfx = engine_core.Graphics;
const Buffer = @This();

const assert = utils.assert;
const log = std.log.scoped(.vk_buffer);

handle: vk.Buffer,
allocation: vma.Allocation,
/// Non-null only for `.host_visible` buffers, which VMA keeps mapped for their whole lifetime.
mapped_data: ?[]u8,
size: u64,
memory_kind: memory_usage.Kind,
usage_set: UsageSet,
current_usage: Usage,

pub const UsageKind = enum {
    binding,
    transfer_src,
    transfer_dst,
};

pub const UsageSet = struct {
    binding: ?Gfx.Buffer.Binding = null,
    transfer_src: bool = false,
    transfer_dst: bool = false,
};

pub const Usage = union(UsageKind) {
    binding: Gfx.Buffer.Binding,
    transfer_src: void,
    transfer_dst: void,
};

pub const CreateInfo = struct {
    size: u64,
    usage_set: UsageSet,
    memory_kind: memory_usage.Kind,

    initial_usage: Usage,
};

const State = struct {
    stage: vk.PipelineStageFlags2,
    access: vk.AccessFlags2,

    const transfer_src: State = .{
        .stage = .{ .copy_bit = true },
        .access = .{ .transfer_read_bit = true },
    };

    const transfer_dst: State = .{
        .stage = .{ .copy_bit = true },
        .access = .{ .transfer_write_bit = true },
    };
};

/// A buffer handle's storage: one `Buffer` for a static buffer, one *per frame slot* for a dynamic
/// one.
///
/// A dynamic buffer is rewritten every frame through a mapping the CPU holds, so a single
/// allocation would have frame N overwriting bytes that frames N-1 and N-2 are still reading. One
/// buffer per slot is the same multiplication `PerFrameCommandPool` and `TransientSetPool` already
/// do, for the same reason, and it keeps the multiplication backend-internal — the app still never
/// learns how many frames are in flight.
///
/// Unlike those two, a slot here is **not** handle-sized: it is the whole buffer, so a dynamic
/// buffer's GPU memory multiplies by `slot_count`. That is inherent to fixing the race rather than
/// incidental; see the note on `max_supported_frames_in_flight` in `common.zig`.
pub const Slots = struct {
    buffers: [common.max_supported_frames_in_flight]Buffer,
    /// How many of `buffers` exist — 1 for a static buffer. Recorded at creation so teardown uses
    /// the count this buffer was built with, not whatever the current policy happens to be.
    slot_count: u32,

    pub fn create(core_handles: *const core.Handles, create_info: *const CreateInfo, slot_count: u32) !Slots {
        assert(
            slot_count >= 1 and slot_count <= common.max_supported_frames_in_flight,
            "buffer slot count {} out of range",
            .{slot_count},
        );

        var buffers: [common.max_supported_frames_in_flight]Buffer = undefined;
        var initialized: usize = 0;
        errdefer for (buffers[0..initialized]) |*buffer| buffer.destroy(core_handles);

        for (buffers[0..slot_count]) |*buffer| {
            buffer.* = try Buffer.create(core_handles, create_info);
            initialized += 1;
        }

        return .{ .buffers = buffers, .slot_count = slot_count };
    }

    pub fn destroy(self: *const Slots, core_handles: *const core.Handles) void {
        for (self.buffers[0..self.slot_count]) |*buffer| buffer.destroy(core_handles);
    }

    /// The buffer a given frame uses.
    ///
    /// `frame_index` is required once there is more than one slot, and ignored for a static buffer,
    /// where every frame shares the single allocation. A null index against a per-frame buffer is
    /// the error rather than a silent slot 0, because writing slot 0 from outside a frame is exactly
    /// the race this type exists to prevent.
    pub fn forFrame(self: *Slots, frame_index: ?usize) !*Buffer {
        if (self.slot_count == 1) return &self.buffers[0];
        const index = frame_index orelse return error.DynamicBufferNeedsFrameScopedWrite;
        return &self.buffers[index % self.slot_count];
    }
};

pub fn create(core_handles: *const core.Handles, create_info: *const CreateInfo) !Buffer {
    assert(create_info.usage_set.binding != null or create_info.usage_set.transfer_src or create_info.usage_set.transfer_dst, "No usage selected for buffer", .{});

    // Only buffers the transfer queue writes into need sharing; a host-visible buffer the CPU maps
    // is never touched by it.
    const sharing = if (create_info.usage_set.transfer_dst)
        core_handles.sharingWithTransfer()
    else
        core.Sharing{};

    const vk_create_info = vk.BufferCreateInfo{
        .size = create_info.size,
        .sharing_mode = sharing.mode,
        .usage = flagsFromUsageSet(create_info.usage_set),
        .queue_family_index_count = sharing.family_count,
        .p_queue_family_indices = sharing.indices(),
    };

    // Allocates and binds in one call; VMA sub-allocates out of larger blocks.
    const result = try core_handles.memory_allocator.createBuffer(
        &vk_create_info,
        memory_usage.allocationInfo(create_info.memory_kind),
    );
    errdefer core_handles.memory_allocator.destroyBuffer(result.buffer, result.allocation);

    const mapped_data: ?[]u8 = if (result.info.mapped_data) |ptr|
        @as([*]u8, @ptrCast(ptr))[0..create_info.size]
    else
        null;

    return .{
        .handle = result.buffer,
        .allocation = result.allocation,
        .mapped_data = mapped_data,
        .size = create_info.size,
        .memory_kind = create_info.memory_kind,
        .usage_set = create_info.usage_set,
        .current_usage = create_info.initial_usage,
    };
}

pub fn destroy(self: *const Buffer, core_handles: *const core.Handles) void {
    core_handles.memory_allocator.destroyBuffer(self.handle, self.allocation);
}

pub fn transition(self: *Buffer, cmd_buffer: vk.CommandBufferProxy, new_usage: Usage) !void {
    if (!self.supportsUsage(new_usage)) {
        log.err("Buffer does not support usage {}", .{new_usage});
        return error.UsageNotSupported;
    }

    if (usageEql(self.current_usage, new_usage)) return;

    const pipeline_barrier = self.pipelineBarrier(0, self.size, stateFromUsage(new_usage));

    const dep_info = vk.DependencyInfo{
        .buffer_memory_barrier_count = 1,
        .p_buffer_memory_barriers = @ptrCast(&pipeline_barrier),
    };

    cmd_buffer.pipelineBarrier2(&dep_info);
    self.current_usage = new_usage;
}

/// Order a copy into this buffer after a previous copy into it.
///
/// `transition` cannot do this: it no-ops when the usage is unchanged, and consecutive copies in one
/// command buffer have no implicit memory dependency. Both sides are transfer stages, so this is
/// legal on a transfer-only queue — unlike naming the buffer's binding usage.
pub fn currentUsageIsTransferDst(self: *const Buffer) bool {
    return self.current_usage == .transfer_dst;
}

pub fn barrierBetweenTransfers(self: *const Buffer, cmd_buffer: vk.CommandBufferProxy) void {
    const pipeline_barrier = self.pipelineBarrier(0, self.size, State.transfer_dst);

    const dep_info = vk.DependencyInfo{
        .buffer_memory_barrier_count = 1,
        .p_buffer_memory_barriers = @ptrCast(&pipeline_barrier),
    };

    cmd_buffer.pipelineBarrier2(&dep_info);
}

fn pipelineBarrier(
    self: *const Buffer,
    offset: u64,
    size: u64,
    new_state: State,
) vk.BufferMemoryBarrier2 {
    assert(offset + size <= self.size, "Barrier out of bounds: buffer size {}, offset {}, barrier size {}, offset + size {}", .{ self.size, offset, size, size + offset });

    const old_state = self.currentState();

    return vk.BufferMemoryBarrier2{
        .src_stage_mask = old_state.stage,
        .src_access_mask = old_state.access,

        .dst_stage_mask = new_state.stage,
        .dst_access_mask = new_state.access,

        .src_queue_family_index = vk.QUEUE_FAMILY_IGNORED,
        .dst_queue_family_index = vk.QUEUE_FAMILY_IGNORED,

        .buffer = self.handle,
        .offset = offset,
        .size = size,
    };
}

fn currentState(self: *const Buffer) State {
    return stateFromUsage(self.current_usage);
}

fn stateFromUsage(usage: Usage) State {
    return switch (usage) {
        .binding => |binding| stateFromBinding(binding),
        .transfer_src => .transfer_src,
        .transfer_dst => .transfer_dst,
    };
}

fn stateFromBinding(binding: Gfx.Buffer.Binding) State {
    return switch (binding) {
        .vertex => .{
            .stage = .{ .vertex_attribute_input_bit = true },
            .access = .{ .vertex_attribute_read_bit = true },
        },
        .index => .{
            .stage = .{ .index_input_bit = true },
            .access = .{ .index_read_bit = true },
        },
        .uniform => .{
            .stage = .{ .vertex_shader_bit = true, .fragment_shader_bit = true },
            .access = .{ .uniform_read_bit = true },
        },
        .storage => .{
            .stage = .{ .vertex_shader_bit = true, .fragment_shader_bit = true },
            .access = .{ .shader_read_bit = true, .shader_write_bit = true },
        },
    };
}

pub fn supportsUsage(self: *const Buffer, usage: Usage) bool {
    return switch (usage) {
        .binding => |lhs| if (self.usage_set.binding) |rhs| lhs == rhs else false,
        .transfer_src => self.usage_set.transfer_src,
        .transfer_dst => self.usage_set.transfer_dst,
    };
}

fn usageEql(lhs: Usage, rhs: Usage) bool {
    if (std.meta.activeTag(lhs) != std.meta.activeTag(rhs)) return false;
    return switch (lhs) {
        .binding => |lhs_binding| lhs_binding == switch (rhs) {
            .binding => |rhs_binding| rhs_binding,
            else => unreachable,
        },
        .transfer_src, .transfer_dst => true,
    };
}

fn flagsFromUsageSet(usage_set: UsageSet) vk.BufferUsageFlags {
    var usage_flags: vk.BufferUsageFlags = .{ .transfer_src_bit = usage_set.transfer_src, .transfer_dst_bit = usage_set.transfer_dst };

    if (usage_set.binding) |binding| switch (binding) {
        .vertex => usage_flags.vertex_buffer_bit = true,
        .index => usage_flags.index_buffer_bit = true,
        .uniform => usage_flags.uniform_buffer_bit = true,
        .storage => usage_flags.storage_buffer_bit = true,
    };
    return usage_flags;
}

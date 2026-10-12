const std = @import("std");
const vk = @import("vulkan");

const utils = @import("utils");
const engine_core = @import("core");
const core = @import("../core.zig");
const vma = @import("vma");
const memory_usage = @import("memory_usage.zig");

const Gpu = engine_core.Gpu;
const Buffer = @This();

const assert = utils.assert;
const log = std.log.scoped(.vk_buffer);

handle: vk.Buffer,
allocation: vma.Allocation,
/// Non-null only for `.host_visible` and `.host_readback` buffers, which VMA keeps mapped for their
/// whole lifetime.
mapped_data: ?[]u8,
/// Created with `.host_readback`, so the mapping may be read. Every other mapping is write-only.
host_readable: bool,
size: u64,
usage_set: UsageSet,
current_usage: Usage,
/// The buffer's GPU address, queried once at creation. Non-null exactly for `.storage` buffers,
/// which are the addressable ones — see `Gpu.Buffer.Binding.storage`.
device_address: ?u64,

pub const UsageKind = enum {
    binding,
    transfer_src,
    transfer_dst,
};

pub const UsageSet = struct {
    binding: ?Gpu.Buffer.Binding = null,
    transfer_src: bool = false,
    transfer_dst: bool = false,
};

pub const Usage = union(UsageKind) {
    binding: Gpu.Buffer.Binding,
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
/// A union rather than an array plus a live count, so "a static buffer keeps a single allocation" is
/// a property of the type instead of a runtime slot-count check, and `forFrame`'s error falls out of
/// the tag. `frames` comes from `VulkanConfig.max_frames_in_flight`, which `ResourceManager` passes
/// straight through.
pub fn Slots(comptime frames: u32) type {
    return union(enum) {
        /// Nothing rewrites a static buffer per frame, so there is no race to fix and no reason to
        /// pay for copies of it.
        static: Buffer,
        /// A dynamic buffer is rewritten every frame through a mapping the CPU holds, so a single
        /// allocation would have frame N overwriting bytes that frames N-1 and N-2 are still
        /// reading. One buffer per slot is the same multiplication `PerFrameCommandPool` and
        /// `Target.OffscreenTarget` do, for the same reason, and it keeps the multiplication
        /// backend-internal — the app still never learns how many frames are in flight.
        ///
        /// Unlike those two, a slot here is **not** handle-sized: it is the whole buffer, so a
        /// dynamic buffer's GPU memory multiplies by `frames` (`BatchRenderer`'s vertex buffer:
        /// 160 KB becomes 480 KB at the default depth of 3). That is inherent to fixing the race
        /// rather than incidental, and it is the reason sizing one for a worst-case batch is not
        /// free. This is the per-frame resource whose count *and* per-slot size both matter.
        dynamic: [frames]Buffer,

        const Self = @This();

        pub const Kind = enum { static, dynamic };

        pub fn create(
            core_handles: *const core.Handles,
            create_info: *const CreateInfo,
            kind: Kind,
        ) !Self {
            switch (kind) {
                .static => return .{ .static = try Buffer.create(core_handles, create_info) },
                .dynamic => {
                    var buffers: [frames]Buffer = undefined;
                    var initialized: usize = 0;
                    errdefer for (buffers[0..initialized]) |*buffer| buffer.destroy(core_handles);

                    for (&buffers) |*buffer| {
                        buffer.* = try Buffer.create(core_handles, create_info);
                        initialized += 1;
                    }

                    return .{ .dynamic = buffers };
                },
            }
        }

        pub fn destroy(self: *const Self, core_handles: *const core.Handles) void {
            switch (self.*) {
                .static => |*buffer| buffer.destroy(core_handles),
                .dynamic => |*buffers| for (buffers) |*buffer| buffer.destroy(core_handles),
            }
        }

        /// The buffer a given frame uses.
        ///
        /// `frame_index` is ignored for a static buffer, where every frame shares the single
        /// allocation, and required for a dynamic one. A null index against a per-frame buffer is
        /// the error rather than a silent slot 0, because writing slot 0 from outside a frame is
        /// exactly the race this type exists to prevent.
        pub fn forFrame(self: *Self, frame_index: ?usize) !*Buffer {
            switch (self.*) {
                .static => |*buffer| return buffer,
                .dynamic => |*buffers| {
                    // Already reduced to `0..frames` by `RenderContext`; see `Target.imageForFrame`,
                    // which takes the same contract.
                    const index = frame_index orelse return error.DynamicBufferNeedsFrameScopedWrite;
                    assert(index < frames, "frame slot {} out of range for a depth of {}", .{ index, frames });
                    return &buffers[index];
                },
            }
        }
    };
}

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

    // Once, here: the address is fixed for the buffer's life, so a per-frame query would be a
    // driver call for a value that never changes.
    const device_address: ?u64 = if (create_info.usage_set.binding == .storage)
        core_handles.device.getBufferDeviceAddress(&.{ .buffer = result.buffer })
    else
        null;

    return .{
        .handle = result.buffer,
        .allocation = result.allocation,
        .mapped_data = mapped_data,
        .host_readable = create_info.memory_kind == .host_readback,
        .size = create_info.size,
        .usage_set = create_info.usage_set,
        .current_usage = create_info.initial_usage,
        .device_address = device_address,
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

fn stateFromBinding(binding: Gpu.Buffer.Binding) State {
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
        // Every storage buffer is addressable. A separate opt-in would be a second flag that has to
        // agree with the first, for a usage bit that costs nothing on the hardware that has it.
        .storage => {
            usage_flags.storage_buffer_bit = true;
            usage_flags.shader_device_address_bit = true;
        },
    };
    return usage_flags;
}

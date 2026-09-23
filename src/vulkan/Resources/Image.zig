const std = @import("std");
const vk = @import("vulkan");
const math = @import("math");
const vk_format = @import("../format.zig");

handle: vk.Image,
view: vk.ImageView,
format: vk.Format,
size: math.Size2Du,
last_usage: Usage,

const Device = vk.DeviceProxy;
const CommandBuffer = vk.CommandBufferProxy;

const Image = @This();

pub const Map = std.AutoArrayHashMapUnmanaged(u32, Image);

pub const ClearValue = union(enum) {
    none,
    color: [4]f32,
    depth_stencil: struct {
        depth: f32,
        stencil: u32,
    },
};

pub const AcquiredAttachment = struct {
    image: *Image,
    final_usage: Image.Usage,
};

pub const Usage = enum {
    undefined,

    color_attachment,
    depth_attachment,
    stencil_attachment,

    transfer_dst,
    shader_read,

    present,
};

pub fn transition(self: *Image, cmd_buffer: CommandBuffer, new_usage: Usage) void {
    self.transitionInner(cmd_buffer, new_usage, .consumed_here);
}

/// Transition the layout on a queue that will *not* be the one consuming the result — an upload on
/// the transfer queue handing an image to the graphics queue.
///
/// The destination stage and access are `NONE`, matching the release half of the canonical
/// release/acquire pattern: the consuming stage belongs to the other queue, so it cannot be named
/// here. A transfer-only family has no `vertex_shader`/`fragment_shader` stage at all, and naming
/// one is a validation error.
///
/// There are no queue family indices because staged resources use *concurrent* sharing, so there is
/// no ownership to transfer — the semaphore between the two submissions carries the dependency. The
/// layout change itself still happens, which is the only reason this barrier exists.
pub fn release(self: *Image, cmd_buffer: CommandBuffer, new_usage: Usage) void {
    self.transitionInner(cmd_buffer, new_usage, .consumed_elsewhere);
}

const Consumer = enum { consumed_here, consumed_elsewhere };

fn transitionInner(self: *Image, cmd_buffer: CommandBuffer, new_usage: Usage, consumer: Consumer) void {
    const old_usage = self.last_usage;

    if (old_usage == new_usage) return;

    const pipeline_barrier = self.barrier(old_usage, new_usage, consumer);

    const dep_info = vk.DependencyInfo{
        .image_memory_barrier_count = 1,
        .p_image_memory_barriers = @ptrCast(&pipeline_barrier),
    };

    cmd_buffer.pipelineBarrier2(&dep_info);

    self.last_usage = new_usage;
}

const State = struct {
    layout: vk.ImageLayout,
    access: vk.AccessFlags2,
    stage: vk.PipelineStageFlags2,
};

fn barrier(
    self: *const Image,
    old_usage: Usage,
    new_usage: Usage,
    consumer: Consumer,
) vk.ImageMemoryBarrier2 {
    const old_state = stateFromUsage(old_usage);
    const new_state = stateFromUsage(new_usage);

    return vk.ImageMemoryBarrier2{
        .src_stage_mask = old_state.stage,
        .src_access_mask = old_state.access,

        // `NONE` when the consumer is on another queue: its stage does not exist here.
        .dst_stage_mask = switch (consumer) {
            .consumed_here => new_state.stage,
            .consumed_elsewhere => .{},
        },
        .dst_access_mask = switch (consumer) {
            .consumed_here => new_state.access,
            .consumed_elsewhere => .{},
        },

        .old_layout = old_state.layout,
        .new_layout = new_state.layout,

        .src_queue_family_index = vk.QUEUE_FAMILY_IGNORED,
        .dst_queue_family_index = vk.QUEUE_FAMILY_IGNORED,

        .image = self.handle,
        .subresource_range = .{
            .aspect_mask = aspectMaskForFormat(self.format),
            .base_mip_level = 0,
            .level_count = 1,
            .base_array_layer = 0,
            .layer_count = 1,
        },
    };
}

fn stateFromUsage(usage: Usage) State {
    return switch (usage) {
        .undefined => .{
            .layout = .undefined,
            .access = .{},
            .stage = .{},
        },
        .color_attachment => .{
            .layout = .color_attachment_optimal,
            .access = .{
                .color_attachment_read_bit = true,
                .color_attachment_write_bit = true,
            },
            .stage = .{ .color_attachment_output_bit = true },
        },
        .depth_attachment, .stencil_attachment => .{
            .layout = .depth_stencil_attachment_optimal,
            .access = .{
                .depth_stencil_attachment_read_bit = true,
                .depth_stencil_attachment_write_bit = true,
            },
            .stage = .{ .early_fragment_tests_bit = true, .late_fragment_tests_bit = true },
        },
        .transfer_dst => .{
            .layout = .transfer_dst_optimal,
            .access = .{ .transfer_write_bit = true },
            .stage = .{ .copy_bit = true },
        },
        .shader_read => .{
            .layout = .shader_read_only_optimal,
            .access = .{ .shader_read_bit = true },
            .stage = .{ .vertex_shader_bit = true, .fragment_shader_bit = true },
        },
        .present => .{
            .layout = .present_src_khr,
            .access = .{},
            .stage = .{ .bottom_of_pipe_bit = true },
        },
    };
}

fn aspectMaskForFormat(raw_format: vk.Format) vk.ImageAspectFlags {
    const attachment_format = vk_format.attachmentFromVulkan(raw_format) catch return .{ .color_bit = true };
    return vk_format.attachmentAspectMask(attachment_format);
}

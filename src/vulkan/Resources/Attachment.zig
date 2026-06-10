const std = @import("std");
const vk = @import("vulkan");
const math = @import("math");

image: vk.Image,
view: vk.ImageView,
format: vk.Format,
size: math.Size2Du,
last_usage: Usage,

const Device = vk.DeviceProxy;
const CommandBuffer = vk.CommandBufferProxy;

const Attachment = @This();

pub const Map = std.AutoArrayHashMapUnmanaged(u32, Attachment);

pub const ClearValue = union(enum) {
    none,

    color: [4]f32,
    depth_stencil: struct {
        depth: f32,
        stencil: u32,
    },
};

pub fn transition(self: *Attachment, cmd_buffer: CommandBuffer, new_usage: Usage) void {
    const old_usage = self.last_usage;

    if (old_usage == new_usage) return;

    const old_state = old_usage.state();
    const new_state = new_usage.state();

    const barrier = vk.ImageMemoryBarrier2{
        .src_stage_mask = old_state.stage,
        .src_access_mask = old_state.access,

        .dst_stage_mask = new_state.stage,
        .dst_access_mask = new_state.access,

        .old_layout = old_state.layout,
        .new_layout = new_state.layout,

        .src_queue_family_index = vk.QUEUE_FAMILY_IGNORED,
        .dst_queue_family_index = vk.QUEUE_FAMILY_IGNORED,

        .image = self.image,

        .subresource_range = .{
            .aspect_mask = aspectMaskForFormat(self.format),
            .base_mip_level = 0,
            .level_count = 1,
            .base_array_layer = 0,
            .layer_count = 1,
        },
    };

    const dep_info = vk.DependencyInfo{
        .image_memory_barrier_count = 1,
        .p_image_memory_barriers = @ptrCast(&barrier),
    };

    cmd_buffer.pipelineBarrier2(&dep_info);

    self.last_usage = new_usage;
}

pub const Usage = enum {
    undefined,

    color_attachment,
    depth_attachment,
    stencil_attachment,

    present,

    pub fn state(self: Usage) State {
        return switch (self) {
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
            .present => .{
                .layout = .present_src_khr,
                .access = .{},
                .stage = .{ .bottom_of_pipe_bit = true },
            },
        };
    }
};

const State = struct {
    layout: vk.ImageLayout,
    access: vk.AccessFlags2,
    stage: vk.PipelineStageFlags2,
};

fn aspectMaskForFormat(format: vk.Format) vk.ImageAspectFlags {
    return switch (format) {
        // depth formats
        .d16_unorm,
        .d32_sfloat,
        => .{ .depth_bit = true },

        // stencil-only (rare)
        .s8_uint => .{ .stencil_bit = true },

        // depth + stencil
        .d24_unorm_s8_uint,
        .d32_sfloat_s8_uint,
        => .{
            .depth_bit = true,
            .stencil_bit = true,
        },

        else => .{ .color_bit = true },
    };
}

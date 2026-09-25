const std = @import("std");
const vk = @import("vulkan");
const math = @import("math");
const engine_core = @import("core");

const core = @import("../core.zig");
const vk_format = @import("../format.zig");
const Image = @import("Image.zig");
const vma = @import("vma");
const memory_usage = @import("memory_usage.zig");

const Gfx = engine_core.Graphics;

/// An engine-owned render target: a depth buffer, or colour a later pass samples.
///
/// One target is `frames` images, one per frame in flight, so two frames never write the same image.
/// The caller sees a single handle and never indexes this; `RenderPass.begin` picks the image for the
/// frame recording into it. A slot is a 32-byte `Image` plus its allocation, and every one is real —
/// the arrays are exactly `VulkanConfig.max_frames_in_flight` long, not a ceiling.
pub fn OffscreenTarget(comptime frames: u32) type {
    return struct {
        images: [frames]Image,
        allocations: [frames]vma.Allocation,
        format: Gfx.Format,
        size: math.Size2Du,
        sampled: bool,

        const Self = @This();

        pub fn create(core_handles: *const core.Handles, desc: Gfx.OffscreenTarget.Desc) !Self {
            if (desc.size.width == 0 or desc.size.height == 0) return error.InvalidOffscreenTargetSize;

            const format = toVulkan(desc.format);
            const aspect_mask = vk_format.attachmentAspectMask(desc.format);

            var images: [frames]Image = undefined;
            var allocations: [frames]vma.Allocation = undefined;
            var initialized: u32 = 0;
            errdefer for (images[0..initialized], allocations[0..initialized]) |image, allocation| {
                core_handles.device.destroyImageView(image.view, core_handles.vk_allocator);
                core_handles.memory_allocator.destroyImage(image.handle, allocation);
            };

            while (initialized < frames) : (initialized += 1) {
                const created = try createImage(core_handles, desc, format, aspect_mask);
                images[initialized] = created.image;
                allocations[initialized] = created.allocation;
            }

            return .{
                .images = images,
                .allocations = allocations,
                .format = desc.format,
                .size = desc.size,
                .sampled = desc.sampled,
            };
        }

        pub fn destroy(self: *const Self, core_handles: *const core.Handles) void {
            for (self.images, self.allocations) |image, allocation| {
                core_handles.device.destroyImageView(image.view, core_handles.vk_allocator);
                core_handles.memory_allocator.destroyImage(image.handle, allocation);
            }
        }

        /// The image this target uses for the frame occupying `frame_index`.
        pub fn imageForFrame(self: *Self, frame_index: usize) *Image {
            return &self.images[frame_index];
        }

        /// What a pass attaching this target is doing to it.
        pub fn attachmentUsage(self: *const Self) Image.Usage {
            return switch (self.format) {
                .color => .color_attachment,
                .depth => .depth_attachment,
                .stencil => .stencil_attachment,
                .depth_stencil => .depth_attachment,
            };
        }

        pub fn isColor(self: *const Self) bool {
            return self.format == .color;
        }
    };
}

const CreatedImage = struct {
    image: Image,
    allocation: vma.Allocation,
};

fn createImage(
    core_handles: *const core.Handles,
    desc: Gfx.OffscreenTarget.Desc,
    format: vk.Format,
    aspect_mask: vk.ImageAspectFlags,
) !CreatedImage {
    var usage: vk.ImageUsageFlags = switch (desc.format) {
        .color => .{ .color_attachment_bit = true },
        .depth, .stencil, .depth_stencil => .{ .depth_stencil_attachment_bit = true },
    };
    if (desc.sampled) usage.sampled_bit = true;

    const create_info = vk.ImageCreateInfo{
        .image_type = .@"2d",
        .format = format,
        .extent = .{ .width = desc.size.width, .height = desc.size.height, .depth = 1 },
        .mip_levels = 1,
        .array_layers = 1,
        .samples = .{ .@"1_bit" = true },
        .tiling = .optimal,
        .usage = usage,
        .sharing_mode = .exclusive,
        .initial_layout = .undefined,
    };

    const result = try core_handles.memory_allocator.createImage(
        &create_info,
        memory_usage.allocationInfo(.device_local),
    );
    errdefer core_handles.memory_allocator.destroyImage(result.image, result.allocation);
    const handle = result.image;

    const view_create_info = vk.ImageViewCreateInfo{
        .image = handle,
        .view_type = .@"2d",
        .format = format,
        .components = .{ .r = .identity, .g = .identity, .b = .identity, .a = .identity },
        .subresource_range = .{
            .aspect_mask = aspect_mask,
            .base_mip_level = 0,
            .level_count = 1,
            .base_array_layer = 0,
            .layer_count = 1,
        },
    };

    const view = try core_handles.device.createImageView(&view_create_info, core_handles.vk_allocator);
    errdefer core_handles.device.destroyImageView(view, core_handles.vk_allocator);

    return .{
        .image = .{
            .handle = handle,
            .view = view,
            .format = format,
            .size = desc.size,
            .last_usage = .undefined,
        },
        .allocation = result.allocation,
    };
}

fn toVulkan(format: Gfx.Format) vk.Format {
    return switch (format) {
        .color => |color| vk_format.toVulkanColor(color),
        .depth => |depth| vk_format.toVulkanDepth(depth),
        .stencil => |stencil| vk_format.toVulkanStencil(stencil),
        .depth_stencil => |ds| vk_format.toVulkanDepthStencil(ds),
    };
}

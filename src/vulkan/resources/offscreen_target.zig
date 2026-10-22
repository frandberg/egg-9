const vk = @import("vulkan");
const math = @import("math");
const core = @import("core");

const device = @import("../device/device.zig");
const vk_format = @import("format.zig");
const Image = @import("Image.zig");
const vma = @import("vma");
const memory_usage = @import("memory_usage.zig");
const utils = @import("utils");

const Gpu = core.Gpu;
const assert = utils.assert;

/// An engine-owned render target: a depth buffer, or colour a later pass samples.
///
/// One target is `frames` images, one per frame in flight, so two frames never write the same image.
/// The caller sees a single handle and never indexes this; `RenderPass.begin` picks the image for the
/// frame recording into it. A slot is an `Image` plus its allocation, and the arrays are exactly
/// `VulkanConfig.max_frames_in_flight` long.
pub fn OffscreenTarget(comptime frames: u32) type {
    return struct {
        images: [frames]Image,
        allocations: [frames]vma.Allocation,
        format: Gpu.Format,
        size: math.Size2Du,
        sampled: bool,
        readable: bool,
        /// The first of `frames` consecutive elements in the global texture table, one per frame
        /// slot, when `sampled`. Set by `ResourceManager` once written.
        table_base: ?u32 = null,

        const Self = @This();

        pub fn create(core_handles: *const device.Handles, desc: Gpu.OffscreenTarget.Desc) !Self {
            if (desc.size.width == 0 or desc.size.height == 0) return error.InvalidOffscreenTargetSize;
            switch (desc.format) {
                .color, .depth => {},
                // No pipeline declares a stencil format or stencil state, so nothing could draw into
                // a pass attaching one, and a sampled one would need a view per aspect.
                .stencil, .depth_stencil => return error.StencilNotSupported,
            }
            // Checked here, at creation, rather than at the copy: a target that can never be read
            // back should not be creatable as one.
            if (desc.readable and Gpu.OffscreenTarget.readbackSize(desc.size, desc.format) == null) {
                return error.ReadbackFormatUnsupported;
            }

            const format = vk_format.attachmentToVulkan(desc.format);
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
                .readable = desc.readable,
            };
        }

        pub fn destroy(self: *const Self, core_handles: *const device.Handles) void {
            for (self.images, self.allocations) |image, allocation| {
                core_handles.device.destroyImageView(image.view, core_handles.vk_allocator);
                core_handles.memory_allocator.destroyImage(image.handle, allocation);
            }
        }

        /// The image this target uses for the frame occupying slot `frame_index`.
        ///
        /// Already reduced to `0..frames` by `RenderContext`, which is the only thing that knows the
        /// frame counter — the same contract `Buffer.Slots.forFrame` takes.
        pub fn imageForFrame(self: *Self, frame_index: usize) *Image {
            assert(frame_index < frames, "frame slot {} out of range for a depth of {}", .{ frame_index, frames });
            return &self.images[frame_index];
        }

        /// What a pass attaching this target is doing to it.
        pub fn attachmentUsage(self: *const Self) Image.Usage {
            return switch (self.format) {
                .color => .color_attachment,
                .depth => .depth_attachment,
                .stencil, .depth_stencil => unreachable, // Refused by `create`.
            };
        }
    };
}

const CreatedImage = struct {
    image: Image,
    allocation: vma.Allocation,
};

fn createImage(
    core_handles: *const device.Handles,
    desc: Gpu.OffscreenTarget.Desc,
    format: vk.Format,
    aspect_mask: vk.ImageAspectFlags,
) !CreatedImage {
    var usage: vk.ImageUsageFlags = switch (desc.format) {
        .color => .{ .color_attachment = true },
        .depth => .{ .depth_stencil_attachment = true },
        .stencil, .depth_stencil => unreachable, // Refused by `create`.
    };
    if (desc.sampled) usage.sampled = true;
    if (desc.readable) usage.transfer_src = true;

    const create_info = vk.ImageCreateInfo{
        .image_type = .@"2d",
        .format = format,
        .extent = .{ .width = desc.size.width, .height = desc.size.height, .depth = 1 },
        .mip_levels = 1,
        .array_layers = 1,
        .samples = .{ .@"1" = true },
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

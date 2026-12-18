const vk = @import("vulkan");
const math = @import("math");
const gpu_parts = @import("gpu_parts");
const core = @import("core");

const device = @import("../device/device.zig");
const vk_format = @import("format.zig");
const Image = @import("Image.zig");
const vma = @import("vma");
const utils = @import("utils");

const Gpu = core.Gpu;
const assert = utils.assert;

/// An engine-owned render target: a depth buffer, or color a later pass samples.
///
/// One target is `frames` images, one per frame in flight, so two frames never write the same image.
/// The caller sees a single handle and never indexes this; `RenderPass.begin` picks the image for the
/// frame recording into it. A slot is an `Image` plus its allocation, and the arrays are exactly
/// `GpuConfig.max_frames_in_flight` long.
/// What `create` fails with: allocating each slot's image and view, and a size of no area, a stencil
/// format, a readback of a format that cannot be read, and a multisampled target sampled or read.
pub const CreateError = vma.Error || vk.DeviceWrapper.CreateImageViewError || gpu_parts.offscreen_target.CheckError;

pub fn OffscreenTarget(comptime frames: u32) type {
    return struct {
        images: [frames]Image,
        allocations: [frames]vma.Allocation,
        format: Gpu.Format,
        size: math.Size2Du,
        sampled: bool,
        readable: bool,
        samples: Gpu.Samples,
        /// The first of `frames` consecutive elements in the global texture table, one per frame
        /// slot, when `sampled`. Set by `ResourceManager` once written.
        table_base: ?u32 = null,

        const Self = @This();

        pub fn create(core_handles: *const device.Handles, desc: Gpu.OffscreenTarget.Desc) CreateError!Self {
            try gpu_parts.offscreen_target.checkDesc(desc);

            const format = vk_format.attachmentToVulkan(desc.format);

            var images: [frames]Image = undefined;
            var allocations: [frames]vma.Allocation = undefined;
            var initialized: u32 = 0;
            errdefer for (images[0..initialized], allocations[0..initialized]) |image, allocation| {
                image.destroyAllocated(core_handles, allocation);
            };

            while (initialized < frames) : (initialized += 1) {
                const created = try createImage(core_handles, desc, format);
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
                .samples = desc.samples,
            };
        }

        pub fn destroy(self: *const Self, core_handles: *const device.Handles) void {
            for (&self.images, self.allocations) |*image, allocation| image.destroyAllocated(core_handles, allocation);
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

fn createImage(core_handles: *const device.Handles, desc: Gpu.OffscreenTarget.Desc, format: vk.Format) !Image.Allocated {
    var usage: vk.ImageUsageFlags = switch (desc.format) {
        .color => .{ .color_attachment = true },
        .depth => .{ .depth_stencil_attachment = true },
        .stencil, .depth_stencil => unreachable, // Refused by `create`.
    };
    if (desc.sampled) usage.sampled = true;
    if (desc.readable) usage.transfer_src = true;

    return Image.createAllocated(core_handles, &.{
        .image_type = .@"2d",
        .format = format,
        .extent = .{ .width = desc.size.width, .height = desc.size.height, .depth = 1 },
        .mip_levels = 1,
        .array_layers = 1,
        .samples = vk_format.samplesToVulkan(desc.samples),
        .tiling = .optimal,
        .usage = usage,
        .sharing_mode = .exclusive,
        .initial_layout = .undefined,
    });
}

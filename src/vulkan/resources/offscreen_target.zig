const vk = @import("vulkan");
const math = @import("math");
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
pub const CreateError = vma.Error || vk.DeviceWrapper.CreateImageViewError || error{ OffscreenTargetSizeInvalid, StencilUnsupported, ReadbackFormatUnsupported, MultisampledReadUnsupported };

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
            if (desc.size.width == 0 or desc.size.height == 0) return error.OffscreenTargetSizeInvalid;
            switch (desc.format) {
                .color, .depth => {},
                // No pipeline declares a stencil format or stencil state, so nothing could draw into
                // a pass attaching one, and a sampled one would need a view per aspect.
                .stencil, .depth_stencil => return error.StencilUnsupported,
            }
            // No table element can name a multisampled image, and a copy reads one sample.
            if (desc.samples != .one and (desc.sampled or desc.readable)) return error.MultisampledReadUnsupported;
            // Checked here, at creation, rather than at the copy: a target that can never be read
            // back should not be creatable as one.
            if (desc.readable and Gpu.OffscreenTarget.computeReadbackSize(desc.size, desc.format) == null) {
                return error.ReadbackFormatUnsupported;
            }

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

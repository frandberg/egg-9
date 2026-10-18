const vk = @import("vulkan");
const engine_core = @import("core");

const core = @import("../device/device.zig");
const vk_format = @import("format.zig");
const Image = @import("Image.zig");
const vma = @import("vma");
const memory_usage = @import("memory_usage.zig");

const Gpu = engine_core.Gpu;
const Texture = @This();

image: Image,
allocation: vma.Allocation,
format: Gpu.Format.Color,
/// Its element in the global texture table (`GlobalTables`), set by `ResourceManager` once written.
table_index: u32 = undefined,

pub fn create(core_handles: *const core.Handles, desc: Gpu.Texture.Desc) !Texture {
    if (desc.size.width == 0 or desc.size.height == 0) return error.InvalidTextureSize;
    if (desc.mip_levels == 0 or desc.mip_levels > Gpu.Texture.countLevels(desc.size)) return error.InvalidMipLevels;

    const format = vk_format.toVulkanColor(desc.format);
    const sharing = core_handles.sharingWithTransfer();
    const create_info = vk.ImageCreateInfo{
        .image_type = .@"2d",
        .format = format,
        .extent = .{
            .width = desc.size.width,
            .height = desc.size.height,
            .depth = 1,
        },
        .mip_levels = desc.mip_levels,
        .array_layers = 1,
        .samples = .{ .@"1" = true },
        .tiling = .optimal,
        .usage = .{ .transfer_dst = true, .sampled = true },
        // Written on the transfer queue, sampled on graphics.
        .sharing_mode = sharing.mode,
        .queue_family_index_count = sharing.family_count,
        .p_queue_family_indices = sharing.indices(),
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
        .components = .{
            .r = .identity,
            .g = .identity,
            .b = .identity,
            .a = .identity,
        },
        .subresource_range = .{
            .aspect_mask = .{ .color = true },
            .base_mip_level = 0,
            .level_count = desc.mip_levels,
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
            .mip_levels = desc.mip_levels,
            .last_usage = .undefined,
        },
        .allocation = result.allocation,
        .format = desc.format,
    };
}

pub fn destroy(self: *const Texture, core_handles: *const core.Handles) void {
    core_handles.device.destroyImageView(self.image.view, core_handles.vk_allocator);
    core_handles.memory_allocator.destroyImage(self.image.handle, self.allocation);
}


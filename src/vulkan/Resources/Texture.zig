const vk = @import("vulkan");
const engine_core = @import("core");

const core = @import("../device/core.zig");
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
        .mip_levels = 1,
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
        .format = desc.format,
    };
}

pub fn destroy(self: *const Texture, core_handles: *const core.Handles) void {
    core_handles.device.destroyImageView(self.image.view, core_handles.vk_allocator);
    core_handles.memory_allocator.destroyImage(self.image.handle, self.allocation);
}

pub fn texelSize(format: Gpu.Format.Color) !usize {
    return switch (format) {
        .r8_unorm, .r8_snorm, .r8_uscaled, .r8_sscaled, .r8_uint, .r8_sint, .r8_srgb => 1,
        .r8g8_unorm, .r8g8_snorm, .r8g8_uscaled, .r8g8_sscaled, .r8g8_uint, .r8g8_sint, .r8g8_srgb => 2,
        .r8g8b8_unorm,
        .r8g8b8_snorm,
        .r8g8b8_uscaled,
        .r8g8b8_sscaled,
        .r8g8b8_uint,
        .r8g8b8_sint,
        .r8g8b8_srgb,
        .b8g8r8_unorm,
        .b8g8r8_snorm,
        .b8g8r8_uscaled,
        .b8g8r8_sscaled,
        .b8g8r8_uint,
        .b8g8r8_sint,
        .b8g8r8_srgb,
        => 3,
        .r8g8b8a8_unorm,
        .r8g8b8a8_snorm,
        .r8g8b8a8_uscaled,
        .r8g8b8a8_sscaled,
        .r8g8b8a8_uint,
        .r8g8b8a8_sint,
        .r8g8b8a8_srgb,
        .b8g8r8a8_unorm,
        .b8g8r8a8_snorm,
        .b8g8r8a8_uscaled,
        .b8g8r8a8_sscaled,
        .b8g8r8a8_uint,
        .b8g8r8a8_sint,
        .b8g8r8a8_srgb,
        .a8b8g8r8_unorm_pack32,
        .a8b8g8r8_snorm_pack32,
        .a8b8g8r8_uscaled_pack32,
        .a8b8g8r8_sscaled_pack32,
        .a8b8g8r8_uint_pack32,
        .a8b8g8r8_sint_pack32,
        .a8b8g8r8_srgb_pack32,
        => 4,
        .r16_unorm, .r16_snorm, .r16_uscaled, .r16_sscaled, .r16_uint, .r16_sint, .r16_sfloat => 2,
        .r16g16_unorm, .r16g16_snorm, .r16g16_uscaled, .r16g16_sscaled, .r16g16_uint, .r16g16_sint, .r16g16_sfloat => 4,
        .r16g16b16_unorm, .r16g16b16_snorm, .r16g16b16_uscaled, .r16g16b16_sscaled, .r16g16b16_uint, .r16g16b16_sint, .r16g16b16_sfloat => 6,
        .r16g16b16a16_unorm, .r16g16b16a16_snorm, .r16g16b16a16_uscaled, .r16g16b16a16_sscaled, .r16g16b16a16_uint, .r16g16b16a16_sint, .r16g16b16a16_sfloat => 8,
        .r32_uint, .r32_sint, .r32_sfloat => 4,
        .r32g32_uint, .r32g32_sint, .r32g32_sfloat => 8,
        .r32g32b32_uint, .r32g32b32_sint, .r32g32b32_sfloat => 12,
        .r32g32b32a32_uint, .r32g32b32a32_sint, .r32g32b32a32_sfloat => 16,
        else => error.UnsupportedTextureUploadFormat,
    };
}

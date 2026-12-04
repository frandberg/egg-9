const vk = @import("vulkan");
const core = @import("core");

const device = @import("../device/device.zig");
const vk_format = @import("format.zig");
const Image = @import("Image.zig");
const vma = @import("vma");

const Gpu = core.Gpu;
const Texture = @This();

image: Image,
allocation: vma.Allocation,
format: Gpu.Format.Color,
/// Its element in the global texture table (`GlobalTables`), set by `ResourceManager` once written.
table_index: u32 = undefined,

/// What `create` fails with: allocating the image and its view, and a size or a mip chain the
/// texture cannot be.
pub const CreateError = vma.Error || vk.DeviceWrapper.CreateImageViewError || error{ TextureSizeInvalid, MipLevelsInvalid };

pub fn create(core_handles: *const device.Handles, desc: Gpu.Texture.Desc) CreateError!Texture {
    if (desc.size.width == 0 or desc.size.height == 0) return error.TextureSizeInvalid;
    if (desc.mip_levels == 0 or desc.mip_levels > Gpu.Texture.countLevels(desc.size)) return error.MipLevelsInvalid;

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

    const created = try Image.createAllocated(core_handles, &create_info);
    return .{
        .image = created.image,
        .allocation = created.allocation,
        .format = desc.format,
    };
}

pub fn destroy(self: *const Texture, core_handles: *const device.Handles) void {
    self.image.destroyAllocated(core_handles, self.allocation);
}

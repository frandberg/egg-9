const vk = @import("vulkan");
const engine_core = @import("core");

const core = @import("../device/device.zig");

const Gpu = engine_core.Gpu;

handle: vk.Sampler,
/// Its element in the global sampler table (`GlobalTables`), set by `ResourceManager` once written.
table_index: u32 = undefined,

const Sampler = @This();

pub fn create(core_handles: *const core.Handles, desc: Gpu.Sampler.Desc) !Sampler {
    const create_info = vk.SamplerCreateInfo{
        .mag_filter = filterToVk(desc.mag_filter),
        .min_filter = filterToVk(desc.min_filter),
        .mipmap_mode = switch (desc.mipmap_filter) {
            .nearest => .nearest,
            .linear => .linear,
        },
        .address_mode_u = addressModeToVk(desc.address_u),
        .address_mode_v = addressModeToVk(desc.address_v),
        .address_mode_w = addressModeToVk(desc.address_w),
        .mip_lod_bias = 0,
        .anisotropy_enable = .false,
        .max_anisotropy = 1,
        .compare_enable = .false,
        .compare_op = .always,
        .min_lod = 0,
        // Every level the texture has: one of a single level clamps itself to it, so this changes
        // nothing for a texture without mipmaps. It was 0, which would have hidden every level.
        .max_lod = vk.LOD_CLAMP_NONE,
        .border_color = .int_opaque_black,
        .unnormalized_coordinates = .false,
    };

    return .{ .handle = try core_handles.device.createSampler(&create_info, core_handles.vk_allocator) };
}

pub fn destroy(self: Sampler, core_handles: *const core.Handles) void {
    core_handles.device.destroySampler(self.handle, core_handles.vk_allocator);
}

fn filterToVk(filter: Gpu.Sampler.Filter) vk.Filter {
    return switch (filter) {
        .nearest => .nearest,
        .linear => .linear,
    };
}

fn addressModeToVk(mode: Gpu.Sampler.AddressMode) vk.SamplerAddressMode {
    return switch (mode) {
        .repeat => .repeat,
        .mirrored_repeat => .mirrored_repeat,
        .clamp_to_edge => .clamp_to_edge,
        .clamp_to_border => .clamp_to_border,
    };
}

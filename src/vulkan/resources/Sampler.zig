const vk = @import("vulkan");
const core = @import("core");

const device = @import("../device/device.zig");

const Gpu = core.Gpu;

handle: vk.Sampler,
/// Its element in the global sampler table (`GlobalTables`), set by `ResourceManager` once written.
table_index: u32 = undefined,

const Sampler = @This();

pub fn create(core_handles: *const device.Handles, desc: Gpu.Sampler.Desc) vk.DeviceWrapper.CreateSamplerError!Sampler {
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
        // Held to what the device allows, and off where it allows none: asking past the limit, or
        // with the feature off, is a validation error.
        .anisotropy_enable = if (@min(desc.max_anisotropy, core_handles.max_sampler_anisotropy) > 1) .true else .false,
        .max_anisotropy = @max(1, @min(desc.max_anisotropy, core_handles.max_sampler_anisotropy)),
        .compare_enable = .false,
        .compare_op = .always,
        .min_lod = 0,
        // Every level the texture has; a texture of one level clamps itself to it. Not 0, which
        // samples the base level only.
        .max_lod = vk.LOD_CLAMP_NONE,
        .border_color = .int_opaque_black,
        .unnormalized_coordinates = .false,
    };

    return .{ .handle = try core_handles.device.createSampler(&create_info, core_handles.vk_allocator) };
}

pub fn destroy(self: Sampler, core_handles: *const device.Handles) void {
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

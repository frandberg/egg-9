//! The samplers a mesh's textures and its detail map's are read through: one per way of sampling a
//! texture asks for — its filter and its wrap on each axis — made the first time one is asked for and
//! kept. Each takes as much anisotropy as the device allows, so a texture seen at a grazing angle stays
//! sharp along it.

const std = @import("std");
const core = @import("core");
const asset = @import("asset");

const Gpu = core.Gpu;

const Samplers = @This();

/// One way of sampling a texture: what a sampler differs by.
pub const Sampling = struct {
    filter: Gpu.Sampler.Filter,
    wrap_u: Gpu.Sampler.AddressMode,
    wrap_v: Gpu.Sampler.AddressMode,

    /// How a mesh's texture asks to be sampled.
    pub fn of(texture: asset.MeshLayout.Texture) Sampling {
        return .{
            .filter = switch (texture.filter) {
                .linear => .linear,
                .nearest => .nearest,
            },
            .wrap_u = toAddressMode(texture.wrap_u),
            .wrap_v = toAddressMode(texture.wrap_v),
        };
    }
};

samplers: std.AutoArrayHashMapUnmanaged(Sampling, Gpu.Sampler.Handle) = .empty,

pub fn deinit(self: *Samplers, allocator: std.mem.Allocator, gpu: Gpu.Context) void {
    for (self.samplers.values()) |sampler| gpu.destroySampler(sampler);
    self.samplers.deinit(allocator);
}

/// The global index of the sampler sampling as `sampling` says, made the first time it is asked for.
pub fn findIndex(self: *Samplers, allocator: std.mem.Allocator, gpu: Gpu.Context, sampling: Sampling) Gpu.Context.Error!u32 {
    const entry = try self.samplers.getOrPut(allocator, sampling);
    if (!entry.found_existing) {
        errdefer self.samplers.swapRemoveAt(entry.index);
        entry.value_ptr.* = try gpu.createSampler(.{
            .min_filter = sampling.filter,
            .mag_filter = sampling.filter,
            .mipmap_filter = sampling.filter,
            .address_u = sampling.wrap_u,
            .address_v = sampling.wrap_v,
            // Held to `Limits.max_sampler_anisotropy`, 1 on a device without it.
            .max_anisotropy = 16,
        });
    }
    return gpu.samplerIndex(entry.value_ptr.*);
}

fn toAddressMode(wrap: asset.MeshLayout.Wrap) Gpu.Sampler.AddressMode {
    return switch (wrap) {
        .repeat => .repeat,
        .mirrored_repeat => .mirrored_repeat,
        .clamp_to_edge => .clamp_to_edge,
    };
}

//! The samplers a mesh's textures are read through: one per way of sampling a texture asks for — its
//! filter and its wrap on each axis — made the first time one is asked for and kept. Each takes as much
//! anisotropy as the device allows, so a texture seen at a grazing angle stays sharp along it.

const std = @import("std");
const core = @import("core");
const asset = @import("asset");

const Gpu = core.Gpu;

const Samplers = @This();

const Key = struct {
    filter: asset.texture.Filter,
    wrap_u: asset.MeshLayout.Wrap,
    wrap_v: asset.MeshLayout.Wrap,
};

samplers: std.AutoArrayHashMapUnmanaged(Key, Gpu.Sampler.Handle) = .empty,

pub fn deinit(self: *Samplers, allocator: std.mem.Allocator, gpu: Gpu.Context) void {
    for (self.samplers.values()) |sampler| gpu.destroySampler(sampler);
    self.samplers.deinit(allocator);
}

/// The global index of the sampler `texture` is read through, made the first time it is asked for.
pub fn findIndex(self: *Samplers, allocator: std.mem.Allocator, gpu: Gpu.Context, texture: asset.MeshLayout.Texture) Gpu.Context.Error!u32 {
    const key: Key = .{ .filter = texture.filter, .wrap_u = texture.wrap_u, .wrap_v = texture.wrap_v };
    const entry = try self.samplers.getOrPut(allocator, key);
    if (!entry.found_existing) {
        errdefer self.samplers.swapRemoveAt(entry.index);
        const filter: Gpu.Sampler.Filter = switch (texture.filter) {
            .linear => .linear,
            .nearest => .nearest,
        };
        entry.value_ptr.* = try gpu.createSampler(.{
            .min_filter = filter,
            .mag_filter = filter,
            .mipmap_filter = filter,
            .address_u = toAddressMode(texture.wrap_u),
            .address_v = toAddressMode(texture.wrap_v),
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

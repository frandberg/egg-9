//! `Gpu.Limits` as the device reports it.

const std = @import("std");
const harness = @import("harness.zig");

test "the bindless limit is the update-after-bind one, and the query actually ran" {
    const backend = try harness.device(harness.headless(3));
    const vulkan_core = &backend.core;

    const ordinary = vulkan_core.instance.getPhysicalDeviceProperties(vulkan_core.physical_device).limits;
    const bindless = backend.gpuContext().limits().max_bindless_textures;

    // A `p_next` chain wired wrong leaves the indexing properties zeroed, so this reads 0. The spec
    // requires each update-after-bind limit to be at least its ordinary counterpart, so anything
    // below the per-stage sampled-image limit means the wrong struct was read.
    try std.testing.expect(bindless != 0);
    try std.testing.expect(bindless >= ordinary.max_per_stage_descriptor_sampled_images);
}

test "a sampler asking more anisotropy than the device allows is held to it" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    // At least 1, and 1 exactly where the device has no anisotropic filtering.
    try std.testing.expect(gpu.limits().max_sampler_anisotropy >= 1);
    // Past any device's limit: created, and validation-clean only if it was held to the limit — or
    // off, where the feature is.
    const sharp = try gpu.createSampler(.{ .max_anisotropy = 1024 });
    defer gpu.destroySampler(sharp);
    const plain = try gpu.createSampler(.{});
    defer gpu.destroySampler(plain);
}

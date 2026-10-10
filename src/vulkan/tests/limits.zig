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

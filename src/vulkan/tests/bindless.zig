//! The device's global bindless tables: textures and samplers get an index each, sampled offscreen
//! targets a run of them — one per frame slot — and destroying any of them gives its elements back.
//! Exercises `GlobalTables` through `Context` and `CommandBuffer`, the same path every render system
//! takes.

const std = @import("std");
const harness = @import("harness.zig");
const Gpu = @import("core").Gpu;

/// A headless device with a deliberately small texture table, so that exhausting or leaking it shows
/// within a handful of creations.
fn smallTable(comptime frames: u32, comptime textures: u32) @import("config").GpuConfig {
    var cfg = harness.headless(frames);
    cfg.backend.vulkan.max_textures = textures;
    return cfg;
}

test "each texture and sampler has its own global index, and a destroyed one is reused" {
    const backend = try harness.device(smallTable(3, 4));
    const gpu = backend.gpuContext();
    const desc = Gpu.Texture.Desc{ .size = .{ .width = 4, .height = 4 }, .format = .r8g8b8a8_unorm };

    const first = try gpu.createTexture(desc);
    const second = try gpu.createTexture(desc);
    defer gpu.destroyTexture(second);
    const first_index = try gpu.textureIndex(first);
    try std.testing.expect(first_index != try gpu.textureIndex(second));

    // Handed back by the destroy — after its device-idle wait, so nothing in flight can still sample
    // it — and handed straight out again.
    gpu.destroyTexture(first);
    const third = try gpu.createTexture(desc);
    defer gpu.destroyTexture(third);
    try std.testing.expectEqual(first_index, try gpu.textureIndex(third));

    // Four elements: two more fit, a fifth does not.
    const fourth = try gpu.createTexture(desc);
    defer gpu.destroyTexture(fourth);
    const fifth = try gpu.createTexture(desc);
    defer gpu.destroyTexture(fifth);
    try std.testing.expectError(error.TextureTableFull, gpu.createTexture(desc));

    const linear = try gpu.createSampler(.{});
    defer gpu.destroySampler(linear);
    const nearest = try gpu.createSampler(.{ .min_filter = .nearest, .mag_filter = .nearest });
    defer gpu.destroySampler(nearest);
    try std.testing.expect(try gpu.samplerIndex(linear) != try gpu.samplerIndex(nearest));
}

/// Twenty destroy/recreate cycles of a sampled target, one frame each, against a table with room for
/// exactly two runs — what a window being resized does to a scene target.
///
/// It catches both failures this bookkeeping can have. A run that is never given back walks up the
/// table and fails with `error.TextureTableFull` by the third cycle. An index that forgets to add the
/// frame slot reads `{base}` at every depth, which is right at depth 1 and samples another frame's
/// image at 3.
fn expectOffscreenRunsCycleThroughSlots(comptime frames: u32) !void {
    const backend = try harness.device(smallTable(frames, 2 * frames));
    const gpu = backend.gpuContext();

    var seen: std.StaticBitSet(64) = .empty;
    for (0..20) |cycle| {
        // A different size each time, as a window resize would give.
        const target = try gpu.createOffscreenTarget(.{
            .size = .{ .width = 8 + @as(u32, @intCast(cycle)), .height = 8 },
            .format = .{ .color = .r8g8b8a8_unorm },
            .sampled = true,
        });
        defer gpu.destroyOffscreenTarget(target);

        const frame = try backend.beginRendering();
        errdefer harness.abandonFrame(backend);
        const cmd = try frame.commandBuffer();
        seen.set(try cmd.offscreenTextureIndex(target));
        try backend.endRendering();
        try backend.submit();
    }

    // The run is reclaimed every cycle, so it is always the same one, at the bottom of the table; the
    // frames walk every slot of it.
    for (0..seen.capacity()) |index| {
        std.testing.expectEqual(index < frames, seen.isSet(index)) catch |err| {
            std.debug.print("depth {}: table index {} seen={}, expected exactly 0..{}\n", .{ frames, index, seen.isSet(index), frames - 1 });
            return err;
        };
    }
}

test "a destroyed offscreen target's run is reclaimed, and the index tracks the frame slot" {
    try expectOffscreenRunsCycleThroughSlots(1);
    try expectOffscreenRunsCycleThroughSlots(3);
    try expectOffscreenRunsCycleThroughSlots(4);
}

test "only a sampled offscreen target has a table index" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();

    const target = try gpu.createOffscreenTarget(.{
        .size = .{ .width = 8, .height = 8 },
        .format = .{ .color = .r8g8b8a8_unorm },
    });
    defer gpu.destroyOffscreenTarget(target);

    const frame = try backend.beginRendering();
    errdefer harness.abandonFrame(backend);
    const cmd = try frame.commandBuffer();
    try std.testing.expectError(error.OffscreenTargetNotSampled, cmd.offscreenTextureIndex(target));
    try backend.endRendering();
    try backend.submit();
}

test "a sampler past the table's end is refused" {
    const cfg = comptime cfg: {
        var cfg = harness.headless(3);
        cfg.backend.vulkan.max_samplers = 2;
        break :cfg cfg;
    };
    const backend = try harness.device(cfg);
    const gpu = backend.gpuContext();

    const first = try gpu.createSampler(.{});
    defer gpu.destroySampler(first);
    const second = try gpu.createSampler(.{ .min_filter = .nearest });
    defer gpu.destroySampler(second);
    try std.testing.expectError(error.SamplerTableFull, gpu.createSampler(.{ .mag_filter = .nearest }));
}

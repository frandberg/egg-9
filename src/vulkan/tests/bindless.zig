//! The device's global bindless tables: textures and samplers get an index each, sampled offscreen
//! targets a run of them — one per frame slot — and destroying any of them gives its elements back
//! once no submission can name it.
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

const desc = Gpu.Texture.Desc{ .size = .{ .width = 4, .height = 4 }, .format = .r8g8b8a8_unorm };

test "each texture and sampler has its own global index, and a destroyed one is reused" {
    const backend = try harness.device(smallTable(3, 4));
    const gpu = backend.gpuContext();
    // What earlier tests on this device destroyed, released.
    try backend.waitIdle();

    const first = try gpu.createTexture(desc);
    const second = try gpu.createTexture(desc);
    defer gpu.destroyTexture(second);
    const first_index = try gpu.textureIndex(first);
    try std.testing.expect(first_index != try gpu.textureIndex(second));

    // Handed back once nothing submitted can sample it — with the device idle, at once — and handed
    // straight out again.
    gpu.destroyTexture(first);
    try backend.waitIdle();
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

test "a texture destroyed while a frame records keeps its element until that frame has run" {
    const backend = try harness.device(smallTable(3, 4));
    const gpu = backend.gpuContext();
    try backend.waitIdle();

    const texture = try gpu.createTexture(desc);
    const index = try gpu.textureIndex(texture);

    _ = try backend.beginRendering();
    errdefer harness.abandonFrame(backend);
    // The frame may name it and is not submitted yet, so no wait covers it: an element handed out
    // now would be sampled by that frame as another texture.
    gpu.destroyTexture(texture);
    try backend.waitIdle();
    const during = try gpu.createTexture(desc);
    defer gpu.destroyTexture(during);
    try std.testing.expect(try gpu.textureIndex(during) != index);
    try backend.endRendering();
    try backend.submit();

    try backend.waitIdle();
    const after = try gpu.createTexture(desc);
    defer gpu.destroyTexture(after);
    try std.testing.expectEqual(index, try gpu.textureIndex(after));
}

test "a texture destroyed in a frame that is cancelled waits for nothing it recorded" {
    const backend = try harness.device(smallTable(3, 4));
    const gpu = backend.gpuContext();
    try backend.waitIdle();

    const texture = try gpu.createTexture(desc);
    const index = try gpu.textureIndex(texture);
    _ = try backend.beginRendering();
    gpu.destroyTexture(texture);
    backend.cancelFrame();

    try backend.waitIdle();
    const after = try gpu.createTexture(desc);
    defer gpu.destroyTexture(after);
    try std.testing.expectEqual(index, try gpu.textureIndex(after));
}

test "a full table waits for the elements of what was destroyed, but not for a frame still recording" {
    const backend = try harness.device(smallTable(3, 4));
    const gpu = backend.gpuContext();
    try backend.waitIdle();

    var textures: [4]Gpu.Texture.Handle = undefined;
    for (&textures) |*texture| texture.* = try gpu.createTexture(desc);
    defer for (textures[1..]) |texture| gpu.destroyTexture(texture);
    const index = try gpu.textureIndex(textures[0]);

    _ = try backend.beginRendering();
    errdefer harness.abandonFrame(backend);
    gpu.destroyTexture(textures[0]);
    // Waiting for a frame that is not submitted would never return.
    try std.testing.expectError(error.TextureTableFull, gpu.createTexture(desc));
    try backend.endRendering();
    try backend.submit();

    // Submitted, the frame is waited for, however far it has run.
    const replacement = try gpu.createTexture(desc);
    defer gpu.destroyTexture(replacement);
    try std.testing.expectEqual(index, try gpu.textureIndex(replacement));
}

/// Twenty destroy/recreate cycles of a sampled target, one frame each, against a table with room for
/// exactly two runs — what a window being resized does to a scene target.
///
/// It catches both failures this bookkeeping can have. A run that is never given back walks up the
/// table and fails with `error.TextureTableFull` by the third cycle. An index that forgets to add the
/// frame slot reads a run's base at every depth, which is right at depth 1 and samples another
/// frame's image at 3.
fn expectOffscreenRunsCycleThroughSlots(comptime frames: u32) !void {
    const backend = try harness.device(smallTable(frames, 2 * frames));
    const gpu = backend.gpuContext();
    try backend.waitIdle();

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

    // The runs are reclaimed, so a table of two holds every cycle; whichever run a cycle had — one
    // destroyed waits for its frames — the frames walk every slot.
    var slots: std.StaticBitSet(8) = .empty;
    var indices = seen.iterator(.{});
    while (indices.next()) |index| slots.set(index % frames);
    std.testing.expectEqual(frames, slots.count()) catch |err| {
        std.debug.print("depth {}: slots seen {b}, expected all {}\n", .{ frames, slots.mask, frames });
        return err;
    };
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

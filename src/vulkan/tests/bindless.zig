//! Offscreen targets in bindless tables: runs reclaimed when a target is destroyed, and the index
//! tracking the frame slot. Exercises `ResourceManager`'s run bookkeeping through `Context` and
//! `CommandBuffer`, the same path `FullscreenPass` takes.

const std = @import("std");
const gpu = @import("harness.zig");

/// Twenty destroy/recreate cycles of a sampled target, one frame each, against a table with room for
/// exactly two runs. The procedure `src/engine/CLAUDE.md` used to describe by hand, as a test.
///
/// It catches both of the failures that procedure was for. A run that is never reclaimed climbs past
/// the second run and fails with `error.OffscreenTableFull` by the third cycle. An index that forgets
/// to add the frame slot reads `{0}` at every depth, which is right at depth 1 and tears at 3.
fn expectOffscreenRunsCycleThroughSlots(comptime frames: u32) !void {
    const backend = try gpu.device(gpu.headless(frames));
    const graphics = backend.graphicsContext();

    const table_size = 2 * frames;
    const layout = try graphics.createShaderDataLayout(.{ .bindings = &.{.{
        .index = 0,
        .kind = .texture,
        .visibility = .{ .fragment = true },
        .count = table_size,
        .bindless = true,
    }} });
    defer graphics.destroyShaderDataLayout(layout);
    const pool = try graphics.createShaderDataSetPool(.{
        .capacity = .{ .sets = 1, .textures = table_size },
        .bindless = true,
    });
    defer graphics.destroyShaderDataSetPool(pool);
    const set = try graphics.allocateShaderDataSet(pool, layout);

    var seen = std.StaticBitSet(64).initEmpty();
    for (0..20) |cycle| {
        // A different size each time, as a window resize would give.
        const target = try graphics.createOffscreenTarget(.{
            .size = .{ .width = 8 + @as(u32, @intCast(cycle)), .height = 8 },
            .format = .{ .color = .r8g8b8a8_unorm },
            .sampled = true,
        });
        defer graphics.destroyOffscreenTarget(target);
        try graphics.writeOffscreenTarget(set, 0, target);

        const frame = try backend.beginRendering();

        errdefer gpu.abandonFrame(backend);
        const cmd = try frame.commandBuffer();
        seen.set(try cmd.offscreenTextureIndex(set, target));
        try backend.endRendering();
        try backend.submit();
    }

    for (0..seen.capacity()) |index| {
        std.testing.expectEqual(index < frames, seen.isSet(index)) catch |err| {
            std.debug.print("depth {}: table index {} seen={}, expected exactly 0..{}\n", .{ frames, index, seen.isSet(index), frames - 1 });
            return err;
        };
    }
}

test "a destroyed offscreen target's bindless run is reclaimed, and the index tracks the frame slot" {
    try expectOffscreenRunsCycleThroughSlots(1);
    try expectOffscreenRunsCycleThroughSlots(3);
    try expectOffscreenRunsCycleThroughSlots(4);
}

test "a target must be sampled to enter a bindless table" {
    const backend = try gpu.device(gpu.headless(3));
    const graphics = backend.graphicsContext();

    const layout = try graphics.createShaderDataLayout(.{ .bindings = &.{.{
        .index = 0,
        .kind = .texture,
        .visibility = .{ .fragment = true },
        .count = 8,
        .bindless = true,
    }} });
    defer graphics.destroyShaderDataLayout(layout);
    const pool = try graphics.createShaderDataSetPool(.{ .capacity = .{ .sets = 1, .textures = 8 }, .bindless = true });
    defer graphics.destroyShaderDataSetPool(pool);
    const set = try graphics.allocateShaderDataSet(pool, layout);

    const target = try graphics.createOffscreenTarget(.{
        .size = .{ .width = 8, .height = 8 },
        .format = .{ .color = .r8g8b8a8_unorm },
    });
    defer graphics.destroyOffscreenTarget(target);

    try std.testing.expectError(error.OffscreenTargetNotSampled, graphics.writeOffscreenTarget(set, 0, target));
}

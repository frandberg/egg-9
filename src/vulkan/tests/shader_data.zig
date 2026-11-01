//! Shader data against a real device: what a layout, a pool and a write refuse, by name.

const std = @import("std");
const harness = @import("harness.zig");

test "a binding of no elements, or seen by no stage, is refused" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();

    try std.testing.expectError(error.EmptyShaderDataVisibility, gpu.createShaderDataLayout(.{ .bindings = &.{.{ .index = 0, .kind = .sampler, .visibility = .{} }} }));
    try std.testing.expectError(error.EmptyShaderDataBinding, gpu.createShaderDataLayout(.{ .bindings = &.{.{ .index = 0, .kind = .sampler, .visibility = .{ .fragment = true }, .count = 0 }} }));
}

test "a full pool, and a write to a binding the layout lacks, of another kind or past its elements, are refused" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();

    const layout = try gpu.createShaderDataLayout(.{ .bindings = &.{.{ .index = 0, .kind = .sampler, .visibility = .{ .fragment = true }, .count = 2 }} });
    defer gpu.destroyShaderDataLayout(layout);
    const pool = try gpu.createShaderDataSetPool(.{ .capacity = .{ .sets = 1, .samplers = 2 } });
    defer gpu.destroyShaderDataSetPool(pool);

    const set = try gpu.allocateShaderDataSet(pool, layout);
    defer gpu.freeShaderDataSet(set);
    try std.testing.expectError(error.ShaderDataSetPoolFull, gpu.allocateShaderDataSet(pool, layout));

    const sampler = try gpu.createSampler(.{});
    defer gpu.destroySampler(sampler);
    const texture = try gpu.createTexture(.{ .size = .{ .width = 1, .height = 1 }, .format = .r8g8b8a8_unorm });
    defer gpu.destroyTexture(texture);
    try std.testing.expectError(error.ShaderDataBindingNotFound, gpu.writeShaderData(set, &.{.{ .binding = 1, .value = .{ .sampler = sampler } }}));
    try std.testing.expectError(error.ShaderDataBindingKindMismatch, gpu.writeShaderData(set, &.{.{ .binding = 0, .value = .{ .texture = texture } }}));
    try std.testing.expectError(error.ShaderDataArrayElementOutOfBounds, gpu.writeShaderData(set, &.{.{ .binding = 0, .array_element = 2, .value = .{ .sampler = sampler } }}));
}

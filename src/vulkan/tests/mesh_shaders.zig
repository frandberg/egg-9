//! Mesh shaders are not run on Vulkan yet (`src/vulkan/CLAUDE.md`): the device says so, and a mesh
//! pipeline, a layout of constants a mesh shader reads and a mesh draw each refuse by name.

const std = @import("std");
const gpu_parts = @import("gpu_parts");
const Gpu = @import("core").Gpu;
const harness = @import("harness.zig");

test "mesh shaders are refused by name, and the device says it has none" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    try std.testing.expect(!gpu.limits().mesh_shaders);
    try std.testing.expectError(error.MeshShadersUnsupported, gpu.createPipelineLayout(.{ .shader_constants = &.{.{ .size = 16, .visibility = .{ .mesh = true } }} }));
    const layout = try gpu.createPipelineLayout(.{});
    defer gpu.destroyPipelineLayout(layout);
    const group = gpu_parts.spirv.makeTestModule(.{ 32, 1, 1 });
    try std.testing.expectError(error.MeshShadersUnsupported, gpu.createGraphicsPipeline(.{
        .layout = layout,
        .primitives = .{ .mesh = .{ .spirv = &group, .msl = "" } },
        .fragment_shader = .{ .spirv = &group, .msl = "" },
        .color_formats = &.{.r8g8b8a8_unorm},
    }));

    const arguments = try gpu.createStaticBuffer(.storage, 16);
    defer gpu.destroyBuffer(arguments);
    const frame = try backend.beginRendering();
    errdefer harness.abandonFrame(backend);
    try std.testing.expectError(error.MeshShadersUnsupported, (try frame.commandBuffer()).drawMeshIndirect(arguments, 0));
    try backend.endRendering();
    try backend.submit();
}

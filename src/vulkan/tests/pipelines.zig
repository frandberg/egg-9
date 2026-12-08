//! Pipelines and their layouts against a real device: what creation refuses, by name, before any
//! shader module is made.

const std = @import("std");
const harness = @import("harness.zig");
const Gpu = @import("core").Gpu;

test "a shader constants range of no bytes, or seen by no stage, is refused" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();

    try std.testing.expectError(error.ShaderConstantsRangeEmpty, gpu.createPipelineLayout(.{ .shader_constants = &.{.{ .size = 0, .visibility = .{ .vertex = true } }} }));
    try std.testing.expectError(error.ShaderConstantsVisibilityEmpty, gpu.createPipelineLayout(.{ .shader_constants = &.{.{ .size = 16, .visibility = .{} }} }));
}

test "a pipeline missing a shader or every attachment format, or with attributes and no stride, is refused" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();

    const layout = try gpu.createPipelineLayout(.{});
    defer gpu.destroyPipelineLayout(layout);
    // Never compiled: every refusal is decided before a shader module is made.
    const code: []const u32 = &.{0x07230203};
    const complete: Gpu.Pipeline.GraphicsDesc = .{
        .layout = layout,
        .primitives = .{ .vertices = .{ .shader = .{ .spirv = code, .msl = "" }, .layout = .{ .stride = 0, .attributes = &.{} } } },
        .fragment_shader = .{ .spirv = code, .msl = "" },
        .color_formats = &.{.r8g8b8a8_unorm},
    };

    var desc = complete;
    desc.primitives.vertices.shader = .{ .spirv = &.{}, .msl = "" };
    try std.testing.expectError(error.VertexShaderCodeMissing, gpu.createGraphicsPipeline(desc));
    desc = complete;
    desc.fragment_shader = .{ .spirv = &.{}, .msl = "" };
    try std.testing.expectError(error.FragmentShaderCodeMissing, gpu.createGraphicsPipeline(desc));
    desc = complete;
    desc.fragment_shader = null;
    try std.testing.expectError(error.FragmentShaderCodeMissing, gpu.createGraphicsPipeline(desc));
    desc = complete;
    desc.color_formats = &.{};
    try std.testing.expectError(error.AttachmentFormatMissing, gpu.createGraphicsPipeline(desc));
    desc.fragment_shader = null;
    try std.testing.expectError(error.AttachmentFormatMissing, gpu.createGraphicsPipeline(desc));
    desc = complete;
    desc.primitives.vertices.layout = .{ .stride = 0, .attributes = &.{.{ .location = 0, .offset = 0, .data_type = .float2 }} };
    try std.testing.expectError(error.VertexStrideInvalid, gpu.createGraphicsPipeline(desc));
}

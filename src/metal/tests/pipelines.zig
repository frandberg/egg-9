//! Pipelines and their layouts against a real device: what creation refuses, by name, before any
//! shader is compiled, and what it reads back from the shaders it compiles.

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
    // Never compiled: every refusal is decided before a shader is.
    const code: [:0]const u8 = "never compiled";
    const complete: Gpu.Pipeline.GraphicsDesc = .{
        .layout = layout,
        .primitives = .{ .vertices = .{ .shader = .{ .spirv = &.{}, .msl = code }, .layout = .{ .stride = 0, .attributes = &.{} } } },
        .fragment_shader = .{ .spirv = &.{}, .msl = code },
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

// As the converter writes them (`build/internal/shaders.zig`): the vertex function reads constants
// alone, at buffer 0; the fragment function reads both tables, at 0 and 1, and its constants after.
const vertex_msl =
    \\#include <metal_stdlib>
    \\using namespace metal;
    \\struct Constants { float4 offset; };
    \\struct Out { float4 position [[position]]; };
    \\vertex Out main0(constant Constants& constants [[buffer(0)]], uint vertex_index [[vertex_id]]) {
    \\    Out out;
    \\    out.position = float4(float(vertex_index & 1), float(vertex_index >> 1), 0, 1) + constants.offset;
    \\    return out;
    \\}
;
const fragment_msl =
    \\#include <metal_stdlib>
    \\using namespace metal;
    \\struct Constants { char pad[16]; uint texture_index; uint sampler_index; };
    \\struct Textures { texture2d<float> textures [[id(0)]][1]; };
    \\struct Samplers { sampler samplers [[id(0)]][1]; };
    \\fragment float4 main0(const device Textures& spvDescriptorSet0 [[buffer(0)]], const device Samplers& spvDescriptorSet1 [[buffer(1)]], constant Constants& constants [[buffer(2)]]) {
    \\    return spvDescriptorSet0.textures[constants.texture_index].sample(spvDescriptorSet1.samplers[constants.sampler_index], float2(0.5));
    \\}
;

test "a pipeline finds where each stage reads its constants and whether it reads the tables" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();

    const layout = try gpu.createPipelineLayout(.{ .shader_constants = &.{
        .{ .size = 16, .visibility = .{ .vertex = true } },
        .{ .offset = 16, .size = 8, .visibility = .{ .fragment = true } },
    } });
    defer gpu.destroyPipelineLayout(layout);
    const pipeline = try gpu.createGraphicsPipeline(.{
        .layout = layout,
        .primitives = .{ .vertices = .{ .shader = .{ .spirv = &.{}, .msl = vertex_msl }, .layout = .{ .stride = 0, .attributes = &.{} } } },
        .fragment_shader = .{ .spirv = &.{}, .msl = fragment_msl },
        .color_formats = &.{.r8g8b8a8_unorm},
    });
    defer gpu.destroyPipeline(pipeline);

    const made = backend.resources.getPipeline(pipeline).?;
    try std.testing.expectEqual(@as(?u32, 0), made.primitives.constants_index);
    try std.testing.expect(!made.primitives.reads_tables);
    try std.testing.expectEqual(@as(?u32, 2), made.fragment.constants_index);
    try std.testing.expect(made.fragment.reads_tables);
}

test "a shader that does not compile is refused, the compiler's message logged" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    const layout = try gpu.createPipelineLayout(.{});
    defer gpu.destroyPipelineLayout(layout);

    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    try std.testing.expectError(error.Unexpected, gpu.createGraphicsPipeline(.{
        .layout = layout,
        .primitives = .{ .vertices = .{ .shader = .{ .spirv = &.{}, .msl = "vertex float4 main0() { return undeclared; }" }, .layout = .{ .stride = 0, .attributes = &.{} } } },
        .fragment_shader = .{ .spirv = &.{}, .msl = fragment_msl },
        .color_formats = &.{.r8g8b8a8_unorm},
    }));
}

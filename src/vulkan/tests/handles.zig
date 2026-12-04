//! Handles against a real device: one the backend never issued is refused by name, whichever call
//! names it — never a lookup that finds nothing and carries on.

const std = @import("std");
const math = @import("math");
const harness = @import("harness.zig");
const Gpu = @import("core").Gpu;

test "a handle the backend never issued is refused by name" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();

    try std.testing.expectError(error.BufferNotFound, gpu.beginBufferWrite(Gpu.Buffer.Handle.next(), 0, 4));
    try std.testing.expectError(error.TextureNotFound, gpu.textureIndex(Gpu.Texture.Handle.next()));
    try std.testing.expectError(error.SamplerNotFound, gpu.samplerIndex(Gpu.Sampler.Handle.next()));
    try std.testing.expectError(error.OffscreenTargetNotFound, gpu.offscreenTargetSize(Gpu.OffscreenTarget.Handle.next()));
    try std.testing.expectError(error.SurfaceMissing, gpu.surfaceSize(Gpu.Surface.Handle.next()));
    try std.testing.expectError(error.ShaderDataSetNotFound, gpu.writeShaderData(Gpu.ShaderData.SetHandle.next(), &.{}));
    try std.testing.expectError(error.PipelineLayoutNotFound, gpu.createGraphicsPipeline(.{
        .layout = Gpu.PipelineLayout.Handle.next(),
        .vertex_shader = .{ .code = &.{0} },
        .fragment_shader = .{ .code = &.{0} },
        .vertex_layout = .{ .stride = 0, .attributes = &.{} },
        .color_formats = &.{.r8g8b8a8_unorm},
    }));

    const layout = try gpu.createShaderDataLayout(.{ .bindings = &.{.{ .index = 0, .kind = .sampler, .visibility = .{ .fragment = true } }} });
    defer gpu.destroyShaderDataLayout(layout);
    const pool = try gpu.createShaderDataSetPool(.{ .capacity = .{ .sets = 1, .samplers = 1 } });
    defer gpu.destroyShaderDataSetPool(pool);
    try std.testing.expectError(error.ShaderDataLayoutNotFound, gpu.allocateShaderDataSet(pool, Gpu.ShaderData.LayoutHandle.next()));
    try std.testing.expectError(error.ShaderDataSetPoolNotFound, gpu.allocateShaderDataSet(Gpu.ShaderData.SetPoolHandle.next(), layout));
}

test "a recording refuses a handle the backend never issued" {
    const backend = try harness.device(harness.headless(3));
    const gpu = backend.gpuContext();
    const size: math.Size2Du = .{ .width = 8, .height = 8 };

    const color = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = .r8g8b8a8_unorm } });
    defer gpu.destroyOffscreenTarget(color);
    const pipeline_layout = try gpu.createPipelineLayout(.{});
    defer gpu.destroyPipelineLayout(pipeline_layout);

    const frame = try backend.beginRendering();
    defer harness.abandonFrame(backend);
    const cmd = try frame.commandBuffer();

    try std.testing.expectError(error.OffscreenTargetNotFound, cmd.beginRenderPass(.{
        .color_attachments = &.{.{ .target = .{ .offscreen = Gpu.OffscreenTarget.Handle.next() }, .clear_value = null }},
        .depth_stencil_attachment = null,
        .size = size,
    }));
    try std.testing.expectError(error.SurfaceMissing, cmd.beginRenderPass(.{
        .color_attachments = &.{.{ .target = .{ .surface = Gpu.Surface.Handle.next() }, .clear_value = null }},
        .depth_stencil_attachment = null,
        .size = size,
    }));

    try cmd.beginRenderPass(.{
        .color_attachments = &.{.{ .target = .{ .offscreen = color }, .clear_value = .{ .float = .{ 0, 0, 0, 1 } } }},
        .depth_stencil_attachment = null,
        .size = size,
    });
    try std.testing.expectError(error.PipelineNotFound, cmd.bindPipeline(Gpu.Pipeline.Handle.next()));
    try std.testing.expectError(error.BufferNotFound, cmd.bindVertexBuffer(Gpu.Buffer.Handle.next(), 0));
    try std.testing.expectError(error.PipelineLayoutNotFound, cmd.bindShaderData(Gpu.PipelineLayout.Handle.next(), 1, Gpu.ShaderData.SetHandle.next()));
    try std.testing.expectError(error.ShaderDataSetNotFound, cmd.bindShaderData(pipeline_layout, 1, Gpu.ShaderData.SetHandle.next()));
    cmd.endRenderPass();
}

//! The full-screen triangle: three vertices made from `gl_VertexIndex` (`shaders/fullscreen.vert`),
//! covering the target with no vertex or index buffer — what the background, bloom and post passes
//! each draw, one fragment shader apiece.

const std = @import("std");
const core = @import("core");

const Gpu = core.Gpu;
const shader_code = @import("shader_code.zig");

/// A pipeline drawing the triangle onto `color_format` with `fragment` and `blend`. No depth: a
/// full-screen draw has nothing to test against or keep.
pub fn createPipeline(
    gpu: Gpu.Context,
    layout: Gpu.PipelineLayout.Handle,
    color_format: Gpu.Format.Color,
    fragment: Gpu.Pipeline.ShaderCode,
    blend: ?Gpu.Pipeline.BlendState,
) Gpu.Context.Error!Gpu.Pipeline.Handle {
    return gpu.createGraphicsPipeline(.{
        .layout = layout,
        .color_formats = &.{color_format},
        .depth_format = null,
        .depth_state = null,
        .blend = blend,
        .primitives = .{ .vertices = .{ .shader = shader_code.embed("fullscreen_vert"), .layout = .{ .stride = 0, .attributes = &.{} } } },
        .fragment_shader = fragment,
        // Empty: the vertex shader makes its own positions, so there is no vertex input at all.
    });
}

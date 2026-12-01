//! The full-screen triangle: three vertices made from `gl_VertexIndex` (`shaders/fullscreen.vert`),
//! covering the target with no vertex or index buffer — what the background, bloom and post passes
//! each draw, one fragment shader apiece.

const std = @import("std");
const core = @import("core");

const Gpu = core.Gpu;

/// A pipeline drawing the triangle onto `color_format` with `fragment` (SPIR-V bytes, as `@embedFile`
/// gives them) and `blend`. No depth: a full-screen draw has nothing to test against or keep.
pub fn createPipeline(
    gpu: Gpu.Context,
    layout: Gpu.PipelineLayout.Handle,
    color_format: Gpu.Format.Color,
    comptime fragment: []const u8,
    blend: ?Gpu.Pipeline.BlendState,
) Gpu.Context.Error!Gpu.Pipeline.Handle {
    const vertex_code: []const u32 = @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("fullscreen_vert_shader")));
    const fragment_code: []const u32 = @alignCast(comptime std.mem.bytesAsSlice(u32, fragment));
    return gpu.createGraphicsPipeline(.{
        .layout = layout,
        .color_formats = &.{color_format},
        .depth_format = null,
        .depth_state = null,
        .blend = blend,
        .vertex_shader = .{ .code = vertex_code },
        .fragment_shader = .{ .code = fragment_code },
        // Empty: the vertex shader makes its own positions, so there is no vertex input at all.
        .vertex_layout = .{ .stride = 0, .attributes = &.{} },
    });
}

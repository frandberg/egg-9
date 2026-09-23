const std = @import("std");
const math = @import("math");
const core = @import("core");

const Graphics = core.Graphics;
const rendering = core.rendering;
const Frame = rendering.Frame;
const CommandBuffer = rendering.CommandBuffer;
const SceneTarget = @import("../scene_target/SceneTarget.zig");

const FullscreenPass = @This();

/// Draws one image over the whole of another.
///
/// This is not a quad in a world, which is why it is not a `BatchRenderer` with a single quad: there
/// is no camera, no transform, no batching, no depth and no blending, and the standard full-screen
/// triangle needs no vertex or index buffer at all. Routing it through a quad renderer meant
/// computing aspect → world extent → quad scale → view-projection only to arrive back at the
/// identity, and re-deriving that scale on every resize.
///
/// It is also where post-processing goes. A straight copy is the degenerate case of a pass that
/// tonemaps, grades or filters; everything needed for those is already here except the fragment
/// shader.
graphics: Graphics.Context,
/// Where the result lands — a surface, typically. A plain reference rather than something owned:
/// a swapchain image resizes itself, so there is nothing here to recreate.
output: rendering.RenderTarget,

shader_data_layout: Graphics.ShaderData.LayoutHandle,
pipeline_layout: Graphics.PipelineLayout.Handle,
pipeline: Graphics.Pipeline.Handle,

shader_data_set_pool: Graphics.ShaderData.SetPoolHandle,
command_pool: Graphics.CommandPool.Handle,
sampler: Graphics.Sampler.Handle,

pub fn init(graphics: Graphics.Context, output: rendering.RenderTarget) !FullscreenPass {
    const bindings = shaderDataBindings();
    const shader_data_layout = try graphics.createShaderDataLayout(.{ .bindings = &bindings });
    errdefer graphics.destroyShaderDataLayout(shader_data_layout);

    const pipeline_layout = try graphics.createPipelineLayout(.{
        .shader_data_layouts = &.{shader_data_layout},
        .shader_constants = &.{},
    });
    errdefer graphics.destroyPipelineLayout(pipeline_layout);

    const pipeline = try createPipeline(graphics, output, pipeline_layout);
    errdefer graphics.destroyPipeline(pipeline);

    // `clamp_to_edge` so an edge texel never wraps into the opposite side. At a 1:1 blit linear and
    // nearest agree exactly, because texel centres land on pixel centres; linear is the one that
    // still behaves if the source and output ever differ in size.
    const sampler = try graphics.createSampler(.{
        .address_u = .clamp_to_edge,
        .address_v = .clamp_to_edge,
    });
    errdefer graphics.destroySampler(sampler);

    // One set per frame, one sampler and one texture in it. The slack is for a pass vended more
    // than once in a frame, not for batching — there is nothing here to batch.
    const shader_data_set_pool = try graphics.createShaderDataSetPool(.{
        .capacity = .{ .sets = 4, .samplers = 4, .textures = 4 },
        .usage = .transient,
    });
    errdefer graphics.destroyShaderDataSetPool(shader_data_set_pool);

    const command_pool = try graphics.createCommandPool();
    errdefer graphics.destroyCommandPool(command_pool);

    return .{
        .graphics = graphics,
        .output = output,
        .shader_data_layout = shader_data_layout,
        .pipeline_layout = pipeline_layout,
        .pipeline = pipeline,
        .shader_data_set_pool = shader_data_set_pool,
        .command_pool = command_pool,
        .sampler = sampler,
    };
}

pub fn deinit(self: *FullscreenPass) void {
    self.graphics.destroyCommandPool(self.command_pool);
    self.graphics.destroyShaderDataSetPool(self.shader_data_set_pool);
    self.graphics.destroySampler(self.sampler);
    self.graphics.destroyPipeline(self.pipeline);
    self.graphics.destroyPipelineLayout(self.pipeline_layout);
    self.graphics.destroyShaderDataLayout(self.shader_data_layout);
}

/// Copy `source`'s colour image over the whole output.
///
/// Takes the target by pointer rather than by handle so a resize is invisible here: `SceneTarget`
/// replaces its handles in place and this reads the current ones.
pub fn onRender(self: *FullscreenPass, frame: Frame, source: *const SceneTarget) !void {
    const cmd_buffer = try frame.commandBuffer(self.command_pool);

    // Acquiring the output can fail when a swapchain has gone out of date mid-resize. That is not a
    // frame-killing error — the swapchain rebuilds and the next frame draws.
    self.beginRenderPass(cmd_buffer, source) catch return;
    defer cmd_buffer.endRenderPass();

    try cmd_buffer.bindPipeline(self.pipeline);

    const shader_data_set = (try cmd_buffer.allocateTransientShaderDataSet(
        self.shader_data_set_pool,
        self.shader_data_layout,
    )) orelse return error.ShaderDataSetPoolFull;

    // Must be written through the command buffer: an offscreen target is one image per frame slot,
    // so resolving it needs the frame that is recording.
    try cmd_buffer.writeShaderData(shader_data_set, &.{
        .{ .binding = 0, .value = .{ .sampler = self.sampler }, .array_element = 0 },
        .{ .binding = 1, .value = .{ .texture = source.colorSource() }, .array_element = 0 },
    });
    try cmd_buffer.bindShaderData(self.pipeline_layout, 0, shader_data_set);

    // Three vertices, no buffers bound: `fullscreen.vert` builds the triangle from gl_VertexIndex.
    try cmd_buffer.draw(3, 1, 0, 0);
}

fn beginRenderPass(self: *FullscreenPass, cmd_buffer: CommandBuffer, source: *const SceneTarget) !void {
    const size = try self.output.getSize(self.graphics);

    const color_attachment = rendering.RenderPass.ColorAttachment{
        .target = self.output,
        // The triangle covers every pixel, so this is never seen. It matters only if the draw is
        // dropped, where black is a less confusing result than stale contents.
        .clear_value = .{ .float = .{ 0.0, 0.0, 0.0, 1.0 } },
    };

    try cmd_buffer.beginRenderPass(.{
        .color_attachments = &.{color_attachment},
        .depth_stencil_attachment = null,
        // Naming the source here is what moves it to `shader_read` before rendering opens, which is
        // the only legal point — dynamic rendering forbids transitions between begin and end.
        .sampled_targets = &.{source.color},
        .size = size,
    });
}

fn createPipeline(
    graphics: Graphics.Context,
    output: rendering.RenderTarget,
    pipeline_layout: Graphics.PipelineLayout.Handle,
) !Graphics.Pipeline.Handle {
    const vertex_shader_code: []const u32 = @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("fullscreen_vert_shader")));
    const fragment_shader_code: []const u32 = @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("fullscreen_frag_shader")));

    const format = try output.getFormat(graphics);
    const color_format = switch (format) {
        .color => |color| color,
        else => return error.UnsupportedRenderTargetFormat,
    };

    return graphics.createGraphicsPipeline(.{
        .layout = pipeline_layout,
        .color_formats = &.{color_format},
        // No depth: a copy has nothing to test against and nothing to write.
        .depth_format = null,
        .depth_state = null,
        // No blending either. The source is written through as-is rather than composited against
        // the clear colour, which is what makes this a copy and not a draw.
        .blend = null,
        .vertex_shader = .{ .code = vertex_shader_code },
        .fragment_shader = .{ .code = fragment_shader_code },
        // Empty: the vertex shader generates its own positions, so there is no vertex input at all.
        .vertex_layout = .{ .stride = 0, .attributes = &.{} },
    });
}

fn shaderDataBindings() [2]Graphics.ShaderData.Binding {
    return .{
        .{ .index = 0, .kind = .sampler, .visibility = .{ .fragment = true }, .count = 1 },
        .{ .index = 1, .kind = .texture, .visibility = .{ .fragment = true }, .count = 1 },
    };
}

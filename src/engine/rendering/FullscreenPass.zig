const std = @import("std");
const core = @import("core");

const Gpu = core.Gpu;
const rendering = core.rendering;
const Frame = rendering.Frame;
const CommandBuffer = rendering.CommandBuffer;
const SceneTarget = @import("SceneTarget.zig");
const TextureTable = @import("TextureTable.zig");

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
gpu: Gpu.Context,
/// Where the result lands — a surface, typically. A plain reference rather than something owned:
/// a swapchain image resizes itself, so there is nothing here to recreate.
output: rendering.RenderTarget,
/// Whether this pass must encode sRGB itself, decided once from the output's format.
///
/// An sRGB attachment encodes on write, so the shader must not; any other format does not, so the
/// shader must. `Swapchain` prefers an sRGB surface and virtually every device offers one, which is
/// exactly why the other branch would rot untested if it were implicit — so it is explicit.
encode_srgb: bool,
/// The persistent set: sampler at binding 0, a small bindless table at binding 1.
///
/// This used to be a transient set allocated and written every frame, because the source is an
/// offscreen target — one image per frame slot — and a plain persistent descriptor would have pinned
/// one frame's image. The table holds every slot's image and the recorder picks between them, which
/// is what let the whole transient-descriptor path go.
sources: TextureTable,

pipeline_layout: Gpu.PipelineLayout.Handle,
pipeline: Gpu.Pipeline.Handle,

/// Table elements. Each source costs `max_frames_in_flight` of them, so this holds several distinct
/// sources at any sane frame depth — more than a scene-to-screen blit will ever want.
const max_source_slots = 32;

/// What the fragment shader reads as a push constant.
const Params = extern struct {
    /// Non-zero when the output is not an sRGB format and this pass must encode itself.
    encode_srgb: u32,
    /// Which table element to sample — the source's base slot plus the recording frame's.
    source_index: u32,
};

pub fn init(gpu: Gpu.Context, output: rendering.RenderTarget) !FullscreenPass {
    // Clamped, so the edges of a 1:1 blit never wrap; linear, which a texel-centred 1:1 copy does
    // not distinguish from nearest.
    const sources = try TextureTable.init(gpu, max_source_slots, .{
        .address_u = .clamp_to_edge,
        .address_v = .clamp_to_edge,
    });
    errdefer sources.deinit(gpu);

    const encode_srgb = !(try outputColorFormat(gpu, output)).isSrgb();

    const pipeline_layout = try gpu.createPipelineLayout(.{
        .shader_data_layouts = &.{sources.layout},
        .shader_constants = &.{.{
            .offset = 0,
            .size = @sizeOf(Params),
            .visibility = .{ .fragment = true },
        }},
    });
    errdefer gpu.destroyPipelineLayout(pipeline_layout);

    const pipeline = try createPipeline(gpu, output, pipeline_layout);
    errdefer gpu.destroyPipeline(pipeline);

    return .{
        .gpu = gpu,
        .output = output,
        .encode_srgb = encode_srgb,
        .sources = sources,
        .pipeline_layout = pipeline_layout,
        .pipeline = pipeline,
    };
}

pub fn deinit(self: *FullscreenPass) void {
    self.gpu.destroyPipeline(self.pipeline);
    self.gpu.destroyPipelineLayout(self.pipeline_layout);
    self.sources.deinit(self.gpu);
}

/// Copy `source`'s colour image over the whole output.
///
/// Takes the target by pointer rather than by handle so a resize is invisible here: `SceneTarget`
/// replaces its handles in place and this reads the current ones.
pub fn render(self: *FullscreenPass, frame: Frame, source: *const SceneTarget) !void {
    const cmd_buffer = try frame.commandBuffer();

    self.beginRenderPass(cmd_buffer, source) catch |err| switch (err) {
        // The output is a surface, and a swapchain that has gone out of date mid-resize cannot hand
        // one over. Not frame-killing: it rebuilds itself and the next frame draws. This is the only
        // error that means "skip this frame" — everything else reaching here is a resource or
        // programming fault, and swallowing those made them a silently successful `render`.
        error.FailedToAcquireAttachment => return,
        else => return err,
    };
    defer cmd_buffer.endRenderPass();

    try cmd_buffer.bindPipeline(self.pipeline);

    // Already populated: the sampler at `init`, and each source's images the first time it is seen.
    try cmd_buffer.bindShaderData(self.pipeline_layout, 0, self.sources.set);

    // Idempotent, so this needs no tracking here: the backend places a target's run once and keeps
    // it until the target is destroyed, at which point the run goes back on its free list — which is
    // what stops a window drag from exhausting the table. A `SceneTarget` resize yields a new handle, which simply gets a run of its own.
    try self.gpu.writeOffscreenTarget(self.sources.set, 1, source.color);

    const params = Params{
        .encode_srgb = @intFromBool(self.encode_srgb),
        // Resolved fresh every frame from the *current* handle, which is why a `SceneTarget` resize
        // needs nothing here: a new handle simply gets a new run of slots above.
        .source_index = try cmd_buffer.offscreenTextureIndex(self.sources.set, source.color),
    };
    try cmd_buffer.setShaderConstants(self.pipeline_layout, 0, std.mem.asBytes(&params));

    // Three vertices, no buffers bound: `fullscreen.vert` builds the triangle from gl_VertexIndex.
    try cmd_buffer.draw(3, 1, 0, 0);
}

fn beginRenderPass(self: *FullscreenPass, cmd_buffer: CommandBuffer, source: *const SceneTarget) !void {
    const size = try self.output.getSize(self.gpu);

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
    gpu: Gpu.Context,
    output: rendering.RenderTarget,
    pipeline_layout: Gpu.PipelineLayout.Handle,
) !Gpu.Pipeline.Handle {
    const vertex_shader_code: []const u32 = @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("fullscreen_vert_shader")));
    const fragment_shader_code: []const u32 = @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("fullscreen_frag_shader")));

    const color_format = try outputColorFormat(gpu, output);

    return gpu.createGraphicsPipeline(.{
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

fn outputColorFormat(
    gpu: Gpu.Context,
    output: rendering.RenderTarget,
) !Gpu.Format.Color {
    return switch (try output.getFormat(gpu)) {
        .color => |color| color,
        else => error.UnsupportedRenderTargetFormat,
    };
}

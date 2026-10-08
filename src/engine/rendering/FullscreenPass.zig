const std = @import("std");
const core = @import("core");

const Graphics = core.Graphics;
const rendering = core.rendering;
const Frame = rendering.Frame;
const CommandBuffer = rendering.CommandBuffer;
const SceneTarget = @import("SceneTarget.zig");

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
source_set: Graphics.ShaderData.SetHandle,

shader_data_layout: Graphics.ShaderData.LayoutHandle,
pipeline_layout: Graphics.PipelineLayout.Handle,
pipeline: Graphics.Pipeline.Handle,

shader_data_set_pool: Graphics.ShaderData.SetPoolHandle,
sampler: Graphics.Sampler.Handle,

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

pub fn init(graphics: Graphics.Context, output: rendering.RenderTarget) !FullscreenPass {
    const bindings = shaderDataBindings();
    const shader_data_layout = try graphics.createShaderDataLayout(.{ .bindings = &bindings });
    errdefer graphics.destroyShaderDataLayout(shader_data_layout);

    const encode_srgb = !isSrgb(try outputColorFormat(graphics, output));

    const pipeline_layout = try graphics.createPipelineLayout(.{
        .shader_data_layouts = &.{shader_data_layout},
        .shader_constants = &.{.{
            .offset = 0,
            .size = @sizeOf(Params),
            .visibility = .{ .fragment = true },
        }},
    });
    errdefer graphics.destroyPipelineLayout(pipeline_layout);

    const pipeline = try createPipeline(graphics, output, pipeline_layout);
    errdefer graphics.destroyPipeline(pipeline);

    // `clamp_to_edge` so an edge texel never wraps into the opposite side. At a 1:1 blit linear and
    // nearest agree exactly, because texel centres land on pixel centres; linear is the one that
    // still behaves if the source and output ever differ in size — and it is `Sampler.Desc`'s
    // default, which is why only the address modes appear below.
    const sampler = try graphics.createSampler(.{
        .address_u = .clamp_to_edge,
        .address_v = .clamp_to_edge,
    });
    errdefer graphics.destroySampler(sampler);

    // One set, for the pass's whole life. Nothing here is rebuilt per frame any more.
    const shader_data_set_pool = try graphics.createShaderDataSetPool(.{
        .capacity = .{ .sets = 1, .samplers = 1, .textures = max_source_slots },
        .bindless = true,
    });
    errdefer graphics.destroyShaderDataSetPool(shader_data_set_pool);

    const source_set = try graphics.allocateShaderDataSet(shader_data_set_pool, shader_data_layout);

    try graphics.writeShaderData(source_set, &.{.{
        .binding = 0,
        .value = .{ .sampler = sampler },
        .array_element = 0,
    }});

    return .{
        .graphics = graphics,
        .output = output,
        .encode_srgb = encode_srgb,
        .source_set = source_set,
        .shader_data_layout = shader_data_layout,
        .pipeline_layout = pipeline_layout,
        .pipeline = pipeline,
        .shader_data_set_pool = shader_data_set_pool,
        .sampler = sampler,
    };
}

pub fn deinit(self: *FullscreenPass) void {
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
    try cmd_buffer.bindShaderData(self.pipeline_layout, 0, self.source_set);

    // Idempotent, so this needs no tracking here: the backend places a target's run once and keeps
    // it until the target is destroyed, at which point the run goes back on its free list — which is
    // what stops a window drag from exhausting the table. Leaves
    // it there. A `SceneTarget` resize yields a new handle, which simply gets a run of its own.
    try self.graphics.writeOffscreenTarget(self.source_set, 1, source.color);

    const params = Params{
        .encode_srgb = @intFromBool(self.encode_srgb),
        // Resolved fresh every frame from the *current* handle, which is why a `SceneTarget` resize
        // needs nothing here: a new handle simply gets a new run of slots above.
        .source_index = try cmd_buffer.offscreenTextureIndex(self.source_set, source.color),
    };
    try cmd_buffer.setShaderConstants(self.pipeline_layout, 0, std.mem.asBytes(&params));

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

    const color_format = try outputColorFormat(graphics, output);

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

fn outputColorFormat(
    graphics: Graphics.Context,
    output: rendering.RenderTarget,
) !Graphics.Format.Color {
    return switch (try output.getFormat(graphics)) {
        .color => |color| color,
        else => error.UnsupportedRenderTargetFormat,
    };
}

/// Whether writing to this format applies the sRGB encode in hardware.
///
/// By name rather than by an enumerated list: `Format.Color` mirrors Vulkan's naming and the backend
/// maps it by reflection, so a list here would be a second thing to keep in step.
///
/// **`srgb` is a whole name segment, and it is not always the last one.** This tested the *suffix*,
/// which is right for `b8g8r8a8_srgb` and wrong for `a8b8g8r8_srgb_pack32` — a legal surface format
/// that `Swapchain.selectSurfaceFormat` can reach through its `formats[0]` fallback. Getting it wrong
/// in that direction is the bad one: `encode_srgb` goes true, the shader applies the curve, the
/// hardware applies it again, and the only symptom is a washed-out image.
fn isSrgb(format: Graphics.Format.Color) bool {
    var segments = std.mem.splitScalar(u8, @tagName(format), '_');
    while (segments.next()) |segment| {
        if (std.mem.eql(u8, segment, "srgb")) return true;
    }
    return false;
}

test "sRGB formats are recognised wherever the segment falls in the name" {
    // Suffix, which is the common case and the only one the old suffix test handled.
    try std.testing.expect(isSrgb(.b8g8r8a8_srgb));
    try std.testing.expect(isSrgb(.r8g8b8a8_srgb));
    // Not the suffix. A real surface format, and the reason this is not `endsWith`.
    try std.testing.expect(isSrgb(.a8b8g8r8_srgb_pack32));
    // Mid-name, in the block-compressed families.
    try std.testing.expect(isSrgb(.bc1_rgb_srgb_block));
    try std.testing.expect(isSrgb(.astc_4x_4_srgb_block));

    try std.testing.expect(!isSrgb(.b8g8r8a8_unorm));
    try std.testing.expect(!isSrgb(.r16g16b16a16_sfloat));
    // `srgb` must match as a whole segment: this is the engine's own scene format and is linear.
    try std.testing.expect(!isSrgb(.r8g8b8a8_unorm));
}

fn shaderDataBindings() [2]Graphics.ShaderData.Binding {
    return .{
        .{ .index = 0, .kind = .sampler, .visibility = .{ .fragment = true }, .count = 1 },
        // Bindless so an offscreen target's per-frame images can all live here at once, and so most
        // of the table may stay unwritten. See `ShaderData.Binding.bindless`.
        .{ .index = 1, .kind = .texture, .visibility = .{ .fragment = true }, .count = max_source_slots, .bindless = true },
    };
}

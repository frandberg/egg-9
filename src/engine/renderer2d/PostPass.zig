const std = @import("std");
const core = @import("core");

const Gpu = core.Gpu;
const rendering = core.rendering;
const Frame = rendering.Frame;
const CommandBuffer = rendering.CommandBuffer;
const SceneImages = @import("SceneImages.zig");
const Environment = @import("light/Environment.zig");

const PostPass = @This();

/// Turns the scene into the output: the scene's linear colour multiplied by the light image where the
/// unlit mask lets it, bloom added, exposed and tonemapped, then encoded for the output's format, over
/// the whole of it. At the environment's defaults — unlit, no bloom, exposure 1, no tonemap — it is
/// exactly a copy with an encode, which is what it was first: the blit.
///
/// This is not a quad in a world, which is why it is not a sprite pass drawing one: there is no
/// camera, no transform, no batching, no depth and no blending, and the standard full-screen triangle
/// needs no vertex or index buffer at all.
///
/// **The output is an argument, not a field.** The renderer is handed what to present to each frame
/// — a window's surface, an editor viewport's offscreen target — so this keeps one pipeline per
/// output *format*, built the first time that format is seen. A renderer can present to a surface and
/// to an offscreen image in the same run.
allocator: std.mem.Allocator,
gpu: Gpu.Context,
/// Clamped and linear: one texel to one pixel samples texel centres, where linear and nearest agree,
/// and clamping keeps the far edge from wrapping into the boundary row. Bloom's smaller image is
/// enlarged through it, smoothly.
///
/// The source itself needs nothing written: a sampled offscreen target has a run in the device's
/// global texture table from creation, one element per frame slot, and the recorder says which is
/// current (`CommandBuffer.offscreenTextureIndex`).
sampler: Gpu.Sampler.Handle,
pipeline_layout: Gpu.PipelineLayout.Handle,
/// One per output format seen so far.
pipelines: std.AutoArrayHashMapUnmanaged(Gpu.Format.Color, Gpu.Pipeline.Handle) = .empty,

/// What the fragment shader reads as a push constant.
const Params = extern struct {
    /// Non-zero when the output is not an sRGB format and this pass must encode itself.
    encode_srgb: u32,
    /// Which global table element to sample — the source's run plus the recording frame's slot.
    source_index: u32,
    sampler_index: u32,
    exposure: f32,
    /// `Environment.Tonemap`'s tag, as `color.glsl` numbers it.
    tonemap: u32,
    /// Non-zero when the scene is lit, and `light_index` the light image it is multiplied by.
    lit: u32,
    light_index: u32,
    /// The scene's unlit mask: where it is 1 the light is not applied.
    mask_index: u32,
    /// Non-zero when bloom is added: the image at `bloom_index`, times `bloom_intensity`.
    bloom: u32,
    bloom_index: u32,
    bloom_intensity: f32,
};

/// The bloom the post pass adds: the chain's top level, at its intensity.
pub const Bloom = struct {
    image: Gpu.OffscreenTarget.Handle,
    intensity: f32,
};

pub fn init(allocator: std.mem.Allocator, gpu: Gpu.Context) !PostPass {
    const sampler = try gpu.createSampler(.{ .address_u = .clamp_to_edge, .address_v = .clamp_to_edge });
    errdefer gpu.destroySampler(sampler);

    const pipeline_layout = try gpu.createPipelineLayout(.{
        .shader_constants = &.{.{
            .offset = 0,
            .size = @sizeOf(Params),
            .visibility = .{ .fragment = true },
        }},
    });

    return .{
        .allocator = allocator,
        .gpu = gpu,
        .sampler = sampler,
        .pipeline_layout = pipeline_layout,
    };
}

pub fn deinit(self: *PostPass) void {
    for (self.pipelines.values()) |pipeline| self.gpu.destroyPipeline(pipeline);
    self.pipelines.deinit(self.allocator);
    self.gpu.destroyPipelineLayout(self.pipeline_layout);
    self.gpu.destroySampler(self.sampler);
}

/// `source` over the whole of `output`: lit by `light` if there is one, `bloom` added, exposed and
/// tonemapped as `environment` says — exactly a copy at its defaults.
pub fn render(self: *PostPass, frame: Frame, source: SceneImages, output: rendering.RenderTarget, environment: Environment, light: ?Gpu.OffscreenTarget.Handle, bloom: ?Bloom) !void {
    const output_format = try outputColorFormat(self.gpu, output);
    const pipeline = try self.pipelineFor(output_format);

    const cmd_buffer = try frame.commandBuffer();

    beginRenderPass(self.gpu, cmd_buffer, source, output, light, bloom) catch |err| switch (err) {
        // The output is a surface, and a swapchain that has gone out of date mid-resize cannot hand
        // one over. Not frame-killing: it rebuilds itself and the next frame draws. This is the only
        // error that means "skip this frame" — everything else reaching here is a resource or
        // programming fault, and swallowing those made them a silently successful `render`.
        error.FailedToAcquireAttachment => return,
        else => return err,
    };
    defer cmd_buffer.endRenderPass();

    try cmd_buffer.bindPipeline(pipeline);

    const params = Params{
        // An sRGB attachment encodes on write, so the shader must not; any other format does not, so
        // the shader must. `Swapchain` prefers an sRGB surface and virtually every device offers one,
        // which is exactly why the other branch would rot untested if it were implicit.
        .encode_srgb = @intFromBool(!output_format.isSrgb()),
        // Resolved fresh every frame from the *current* images, which is why a scene resize needs
        // nothing here: the new images got a run of their own when they were created.
        .source_index = try cmd_buffer.offscreenTextureIndex(source.color),
        .sampler_index = try self.gpu.samplerIndex(self.sampler),
        .exposure = environment.exposure,
        .tonemap = @backingInt(environment.tonemap),
        .lit = @intFromBool(light != null),
        .light_index = if (light) |image| try cmd_buffer.offscreenTextureIndex(image) else 0,
        .mask_index = if (light != null) try cmd_buffer.offscreenTextureIndex(source.mask) else 0,
        .bloom = @intFromBool(bloom != null),
        .bloom_index = if (bloom) |added| try cmd_buffer.offscreenTextureIndex(added.image) else 0,
        .bloom_intensity = if (bloom) |added| added.intensity else 0,
    };
    try cmd_buffer.setShaderConstants(self.pipeline_layout, 0, std.mem.asBytes(&params));

    // Three vertices, no buffers bound: `fullscreen.vert` builds the triangle from gl_VertexIndex.
    try cmd_buffer.draw(3, 1, 0, 0);
}

fn pipelineFor(self: *PostPass, format: Gpu.Format.Color) !Gpu.Pipeline.Handle {
    const entry = try self.pipelines.getOrPut(self.allocator, format);
    if (entry.found_existing) return entry.value_ptr.*;
    errdefer self.pipelines.swapRemoveAt(entry.index);
    entry.value_ptr.* = try createPipeline(self.gpu, format, self.pipeline_layout);
    return entry.value_ptr.*;
}

fn beginRenderPass(gpu: Gpu.Context, cmd_buffer: CommandBuffer, source: SceneImages, output: rendering.RenderTarget, light: ?Gpu.OffscreenTarget.Handle, bloom: ?Bloom) !void {
    // The scene, and what the post pass reads beside it: the light and the mask when lit, the bloom.
    var sampled: [4]Gpu.OffscreenTarget.Handle = undefined;
    var count: usize = 0;
    sampled[count] = source.color;
    count += 1;
    if (light) |image| {
        sampled[count] = image;
        sampled[count + 1] = source.mask;
        count += 2;
    }
    if (bloom) |added| {
        sampled[count] = added.image;
        count += 1;
    }
    try cmd_buffer.beginRenderPass(.{
        .color_attachments = &.{.{
            .target = output,
            // The triangle covers every pixel, so this is never seen. It matters only if the draw is
            // dropped, where black is a less confusing result than stale contents.
            .clear_value = .{ .float = .{ 0.0, 0.0, 0.0, 1.0 } },
        }},
        .depth_stencil_attachment = null,
        // Naming the source here is what moves it to `shader_read` before rendering opens, which is
        // the only legal point — dynamic rendering forbids transitions between begin and end.
        .sampled_targets = sampled[0..count],
        .size = try output.getSize(gpu),
    });
}

fn createPipeline(
    gpu: Gpu.Context,
    color_format: Gpu.Format.Color,
    pipeline_layout: Gpu.PipelineLayout.Handle,
) !Gpu.Pipeline.Handle {
    const vertex_shader_code: []const u32 = @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("fullscreen_vert_shader")));
    const fragment_shader_code: []const u32 = @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("fullscreen_frag_shader")));

    return gpu.createGraphicsPipeline(.{
        .layout = pipeline_layout,
        .color_formats = &.{color_format},
        // No depth: a full-screen pass has nothing to test against and nothing to write.
        .depth_format = null,
        .depth_state = null,
        // No blending either: every pixel of the output is written, never composited against what was
        // there.
        .blend = null,
        .vertex_shader = .{ .code = vertex_shader_code },
        .fragment_shader = .{ .code = fragment_shader_code },
        // Empty: the vertex shader generates its own positions, so there is no vertex input at all.
        .vertex_layout = .{ .stride = 0, .attributes = &.{} },
    });
}

fn outputColorFormat(gpu: Gpu.Context, output: rendering.RenderTarget) !Gpu.Format.Color {
    return switch (try output.getFormat(gpu)) {
        .color => |color| color,
        else => error.UnsupportedRenderTargetFormat,
    };
}

//! Turns the 3D scene into the output: its linear color with bloom added, exposed and tonemapped, then
//! encoded for the output's format, over the whole of it — a full-screen triangle. One pipeline per output format, made
//! the first time the format is seen.

const std = @import("std");
const shader_code = @import("../render_parts/shader_code.zig");
const core = @import("core");

const Gpu = core.Gpu;
const rendering = core.rendering;
const SceneImages = @import("SceneImages.zig");
const Environment = @import("light/Environment.zig");
const PipelineCache = @import("../render_parts/pipeline_cache.zig").PipelineCache;
const fullscreen = @import("../render_parts/fullscreen.zig");
const BloomPass = @import("../render_parts/BloomPass.zig");

const PostPass = @This();

allocator: std.mem.Allocator,
gpu: Gpu.Context,
/// Clamped: one texel to one pixel samples texel centers, and clamping keeps the far edge from wrapping.
sampler: Gpu.Sampler.Handle,
pipeline_layout: Gpu.PipelineLayout.Handle,
pipelines: PipelineCache(Gpu.Format.Color) = .{},

/// `post.frag`'s push constants.
const Params = extern struct {
    encode_srgb: u32,
    source_index: u32,
    sampler_index: u32,
    exposure: f32,
    tonemap: u32,
    /// Non-zero when bloom is added: the image at `bloom_index`, times `bloom_intensity`.
    bloom: u32,
    bloom_index: u32,
    bloom_intensity: f32,
};

pub fn init(allocator: std.mem.Allocator, gpu: Gpu.Context) Gpu.Context.Error!PostPass {
    const sampler = try gpu.createSampler(.{ .address_u = .clamp_to_edge, .address_v = .clamp_to_edge });
    errdefer gpu.destroySampler(sampler);
    const pipeline_layout = try gpu.createPipelineLayout(.{
        .shader_constants = &.{.{ .offset = 0, .size = @sizeOf(Params), .visibility = .{ .fragment = true } }},
    });
    return .{ .allocator = allocator, .gpu = gpu, .sampler = sampler, .pipeline_layout = pipeline_layout };
}

pub fn deinit(self: *PostPass) void {
    self.pipelines.deinit(self.allocator, self.gpu);
    self.gpu.destroyPipelineLayout(self.pipeline_layout);
    self.gpu.destroySampler(self.sampler);
}

/// `scene` over the whole of `output`, whose color format is `output_format`, `bloom` added, exposed and
/// tonemapped as `environment` says. Its time on the GPU recorded into `timed`, when given.
pub fn render(self: *PostPass, frame: rendering.Frame, scene: SceneImages, output: rendering.RenderTarget, output_format: Gpu.Format.Color, environment: Environment, bloom: ?BloomPass.Output, timed: ?Gpu.PassTimes.Slot) rendering.CommandBuffer.Error!void {
    const pipeline = try self.pipelines.findOrCreate(self.allocator, self.gpu, output_format, self.pipeline_layout, createPipeline);
    const cmd_buffer = try frame.commandBuffer();
    cmd_buffer.beginRenderPass(.{
        // The triangle covers every pixel; black shows only if the draw is dropped.
        .color_attachments = &.{.{ .target = output, .clear_value = .{ .float = .{ 0, 0, 0, 1 } } }},
        .depth_stencil_attachment = null,
        .sampled_targets = if (bloom) |added| &.{ scene.color, added.image } else &.{scene.color},
        .size = try output.findSize(self.gpu),
        .timed = timed,
    }) catch |err| switch (err) {
        // A swapchain out of date mid-resize rebuilds itself; the next frame draws.
        error.AttachmentUnavailable => return,
        else => return err,
    };
    defer cmd_buffer.endRenderPass();
    try cmd_buffer.bindPipeline(pipeline);
    const params: Params = .{
        .encode_srgb = @intFromBool(!output_format.isSrgb()),
        .source_index = try cmd_buffer.offscreenTextureIndex(scene.color),
        .sampler_index = try self.gpu.samplerIndex(self.sampler),
        .exposure = environment.exposure,
        .tonemap = @backingInt(environment.tonemap),
        .bloom = @intFromBool(bloom != null),
        .bloom_index = if (bloom) |added| try cmd_buffer.offscreenTextureIndex(added.image) else 0,
        .bloom_intensity = if (bloom) |added| added.intensity else 0,
    };
    try cmd_buffer.setShaderConstants(self.pipeline_layout, 0, std.mem.asBytes(&params));
    try cmd_buffer.draw(3, 1, 0, 0);
}

fn createPipeline(gpu: Gpu.Context, color_format: Gpu.Format.Color, pipeline_layout: Gpu.PipelineLayout.Handle) Gpu.Context.Error!Gpu.Pipeline.Handle {
    return fullscreen.createPipeline(gpu, pipeline_layout, color_format, shader_code.embed("post_3d_frag"), null);
}

//! Tiled, parallax-scrolled layers behind the scene, and the scene's clear. Each layer is a
//! full-screen triangle whose fragment shader maps the pixel back to the world and into the layer's
//! tiles (`src/engine/CLAUDE.md`, the background pass). Immediate, like `SpritePass`: `draw` records a
//! layer, `render` draws them in the order recorded — back first — and forgets them.

const std = @import("std");
const shader_code = @import("../render_parts/shader_code.zig");
const math = @import("math");
const core = @import("core");

const Gpu = core.Gpu;
const rendering = core.rendering;
const Frame = rendering.Frame;
const NdcToWorld = @import("../camera/NdcToWorld.zig");
const SceneImages = @import("SceneImages.zig");
const fullscreen = @import("../render_parts/fullscreen.zig");

const BackgroundPass = @This();

allocator: std.mem.Allocator,
gpu: Gpu.Context,
/// `Desc.clear_color`.
clear_color: ?rendering.RenderPass.ColorClearValue,

/// `repeat` on both axes — what lets a layer tile — one per filter. Each layer pushes its texture's
/// global index and the index of the sampler its `filter` names; there is no table here.
linear_sampler: Gpu.Sampler.Handle,
nearest_sampler: Gpu.Sampler.Handle,

pipeline_layout: Gpu.PipelineLayout.Handle,
pipeline: Gpu.Pipeline.Handle,

/// This frame's layers, back first. Scratch, kept only for its capacity.
layers: std.ArrayList(Layer) = .empty,

pub const Desc = struct {
    /// What the scene's color is cleared to before the layers, or `null` to keep it. This pass runs
    /// first, so in `Renderer2D` this is the scene's clear — what shows where no layer covers.
    clear_color: ?rendering.RenderPass.ColorClearValue,
};

/// One background layer: a texture repeated across the world on a grid of `tile_size`, behind every
/// quad. `renderer2d.background.resolve` makes one from a texture asset, its tile and filter the
/// texture's own.
pub const Layer = struct {
    texture: Gpu.Texture.Handle,
    /// The world size of one repeat of the texture, in world units. Its aspect need not match the
    /// image's.
    tile_size: math.Vec2f,
    /// How far the layer moves per unit the camera moves, per axis. 1 is fixed in the world, like a
    /// sprite; 0 is fixed on screen; 0.2 is a far hill. The camera's zoom applies to every layer
    /// whatever its parallax.
    parallax: math.Vec2f = .{ .x = 1, .y = 1 },
    /// Where a tile's bottom-left corner sits, in the layer's own space — the world, at parallax 1.
    offset: math.Vec2f = .{ .x = 0, .y = 0 },
    /// Repeat vertically too. A sky does; a row of hills does not — it is one band of tiles starting
    /// at `offset.y`, transparent above and below, so the layers behind show through.
    repeat_y: bool = true,
    /// Multiplied in, as a quad's tint is: dim or fade a layer without new art.
    tint: math.Color = .white,
    /// How the texture is sampled — usually its own (`texture.MetaData.filter`), as for a quad.
    filter: Gpu.Sampler.Filter = .linear,
};

/// What `background.frag` reads, one per layer.
const PushConstants = extern struct {
    ndc_x: [2]f32,
    ndc_y: [2]f32,
    camera: [2]f32,
    offset: [2]f32,
    tile_size: [2]f32,
    parallax: [2]f32,
    tint: [4]f32,
    texture_index: u32,
    flags: u32,
    sampler_index: u32,

    const repeat_y_bit: u32 = 1;

    comptime {
        // The std430 offsets of `Layer` in `background.frag`: a field moved on one side only samples
        // garbage with no error anywhere.
        std.debug.assert(@offsetOf(PushConstants, "camera") == 16);
        std.debug.assert(@offsetOf(PushConstants, "parallax") == 40);
        std.debug.assert(@offsetOf(PushConstants, "tint") == 48);
        std.debug.assert(@offsetOf(PushConstants, "flags") == 68);
        std.debug.assert(@offsetOf(PushConstants, "sampler_index") == 72);
        std.debug.assert(@sizeOf(PushConstants) == 76);
    }
};

pub fn init(allocator: std.mem.Allocator, gpu: Gpu.Context, formats: SceneImages.Formats, desc: Desc) Gpu.Context.Error!BackgroundPass {
    // `repeat` on both axes, the `Sampler.Desc` default. A band that does not repeat vertically is cut
    // off in the shader rather than by clamping, which would smear its edge row across the rest of the
    // screen.
    const linear_sampler = try gpu.createSampler(.{ .min_filter = .linear, .mag_filter = .linear });
    errdefer gpu.destroySampler(linear_sampler);
    const nearest_sampler = try gpu.createSampler(.{ .min_filter = .nearest, .mag_filter = .nearest });
    errdefer gpu.destroySampler(nearest_sampler);

    const pipeline_layout = try gpu.createPipelineLayout(.{
        .shader_constants = &.{.{
            .offset = 0,
            .size = @sizeOf(PushConstants),
            .visibility = .{ .fragment = true },
        }},
    });
    errdefer gpu.destroyPipelineLayout(pipeline_layout);

    // Layers composite over the clear and over each other: a hill's transparent sky lets the farther
    // layer through.
    const pipeline = try fullscreen.createPipeline(gpu, pipeline_layout, formats.color, shader_code.embed("background_frag"), .alpha);
    errdefer gpu.destroyPipeline(pipeline);

    return .{
        .allocator = allocator,
        .gpu = gpu,
        .clear_color = desc.clear_color,
        .linear_sampler = linear_sampler,
        .nearest_sampler = nearest_sampler,
        .pipeline_layout = pipeline_layout,
        .pipeline = pipeline,
    };
}

pub fn deinit(self: *BackgroundPass) void {
    self.layers.deinit(self.allocator);
    self.gpu.destroyPipeline(self.pipeline);
    self.gpu.destroyPipelineLayout(self.pipeline_layout);
    self.gpu.destroySampler(self.nearest_sampler);
    self.gpu.destroySampler(self.linear_sampler);
}

/// Drops this frame's layers without rendering them, as `render` does after drawing them.
pub fn discard(self: *BackgroundPass) void {
    self.layers.clearRetainingCapacity();
}

/// Records a layer for the next `render`, in front of the ones already recorded.
pub fn draw(self: *BackgroundPass, layer: Layer) std.mem.Allocator.Error!void {
    try self.layers.append(self.allocator, layer);
}

/// Clears `scene`'s color and draws `kept` — the layers the renderer keeps — then this frame's, back
/// first, each pixel mapped to the world by `view`: a camera's, on the scene's size
/// (`Camera.ndcToWorld`).
pub fn render(self: *BackgroundPass, frame: Frame, view: NdcToWorld, scene: SceneImages, kept: []const Layer) rendering.CommandBuffer.Error!void {
    // Every path: a layer surviving into the next frame would draw twice, then keep accumulating.
    defer self.discard();

    // Nothing to clear and nothing to draw: no pass at all, rather than an empty one.
    if (self.clear_color == null and kept.len == 0 and self.layers.items.len == 0) return;

    const cmd_buffer = try frame.commandBuffer();
    try cmd_buffer.beginRenderPass(.{
        .color_attachments = &.{.{ .target = scene.colorTarget(), .clear_value = self.clear_color }},
        // No depth: a background is behind everything by construction, and the sprites' pass clears
        // depth for itself.
        .depth_stencil_attachment = null,
        .size = scene.size,
    });
    defer cmd_buffer.endRenderPass();

    if (kept.len == 0 and self.layers.items.len == 0) return;

    try cmd_buffer.bindPipeline(self.pipeline);
    const linear_index = try self.gpu.samplerIndex(self.linear_sampler);
    const nearest_index = try self.gpu.samplerIndex(self.nearest_sampler);

    // The camera's NDC → world map, taken once a frame: the shader applies it per pixel.
    for ([_][]const Layer{ kept, self.layers.items }) |layers| for (layers) |layer| {
        const constants = PushConstants{
            .ndc_x = .{ view.x.x, view.x.y },
            .ndc_y = .{ view.y.x, view.y.y },
            .camera = .{ view.origin.x, view.origin.y },
            .offset = .{ layer.offset.x, layer.offset.y },
            .tile_size = .{ layer.tile_size.x, layer.tile_size.y },
            .parallax = .{ layer.parallax.x, layer.parallax.y },
            .tint = layer.tint.toArray(),
            .texture_index = try self.gpu.textureIndex(layer.texture),
            .flags = if (layer.repeat_y) PushConstants.repeat_y_bit else 0,
            .sampler_index = switch (layer.filter) {
                .linear => linear_index,
                .nearest => nearest_index,
            },
        };
        try cmd_buffer.setShaderConstants(self.pipeline_layout, 0, std.mem.asBytes(&constants));
        // Three vertices, no buffers: `fullscreen.vert`'s triangle.
        try cmd_buffer.draw(3, 1, 0, 0);
    };
}

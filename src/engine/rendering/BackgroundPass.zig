const std = @import("std");
const math = @import("math");
const core = @import("core");

const Gpu = core.Gpu;
const rendering = core.rendering;
const Frame = rendering.Frame;
const CommandBuffer = rendering.CommandBuffer;
const OrthographicCamera = @import("../camera/camera.zig").Orthographic;
const SceneTarget = @import("SceneTarget.zig");
const TextureTable = @import("TextureTable.zig");

const BackgroundPass = @This();

/// Tiled, parallax-scrolled layers behind the scene, and the scene's clear.
///
/// **Not quads.** A background repeats without end and moves at a fraction of the camera's speed;
/// a quad sits at one place in the world. Doing it with sprites means a quad large enough for any
/// zoom, or copies placed and re-placed to keep up with the camera, and in both cases a sampler that
/// repeats — which `BatchRenderer`'s cannot, since clamping is what keeps sprite edges clean. So each
/// layer is a full-screen triangle whose fragment shader maps the pixel back to the world and from
/// there into the layer's tiles.
///
/// Immediate, like `BatchRenderer`: `draw` records a layer, `render` draws them in the order
/// recorded — back first — and forgets them.
allocator: std.mem.Allocator,
gpu: Gpu.Context,
/// Borrowed, as `BatchRenderer` borrows it, so a resize is invisible here.
target: *const SceneTarget,
/// `Desc.clear_color`.
clear_color: ?rendering.RenderPass.ColorClearValue,

/// The layers' textures, sampled with `repeat`.
textures: TextureTable,
texture_slots: TextureTable.Slots = .{},

pipeline_layout: Gpu.PipelineLayout.Handle,
pipeline: Gpu.Pipeline.Handle,

/// This frame's layers, back first. Scratch, kept only for its capacity.
layers: std.ArrayList(Layer) = .empty,

pub const Desc = struct {
    /// Distinct layer textures this pass can hold. A background is a handful of images, so this is
    /// small; exhausting it is `error.TextureTableFull`.
    max_textures: u32 = 64,
    /// `.nearest` for pixel art, as for `BatchRenderer.Desc.filter`.
    filter: Gpu.Sampler.Filter = .linear,
    /// What the scene's colour is cleared to before the layers, or `null` to keep it. This pass runs
    /// first, so in `Renderer2D` this is the scene's clear — what shows where no layer covers.
    clear_color: ?rendering.RenderPass.ColorClearValue = .{ .float = .{ 0.1, 0.1, 0.1, 1.0 } },
};

/// One background layer: a texture repeated across the world on a grid of `tile_size`.
pub const Layer = struct {
    texture: Gpu.Texture.Handle,
    /// The world size of one repeat of the texture. Its aspect need not match the image's.
    tile_size: math.Vec2f,
    /// How far the layer moves per unit the camera moves, per axis. 1 is fixed in the world, like a
    /// sprite; 0 is fixed on screen; 0.2 is a far hill. Zoom applies to every layer regardless — a
    /// zoom-independent layer would be a field of its own.
    parallax: math.Vec2f = .{ .x = 1, .y = 1 },
    /// Where a tile's bottom-left corner sits, in the layer's own space — the world, at parallax 1.
    offset: math.Vec2f = .{ .x = 0, .y = 0 },
    /// Repeat vertically too. A sky does; a row of hills does not — it is one band of tiles starting
    /// at `offset.y`, transparent above and below, so the layers behind show through.
    repeat_y: bool = true,
    /// Multiplied in, as `BatchRenderer.Quad.tint`: dim or fade a layer without new art.
    tint: math.Vec4f = .{ .x = 1, .y = 1, .z = 1, .w = 1 },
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

    const repeat_y_bit: u32 = 1;

    comptime {
        // The std430 offsets of `Layer` in `background.frag`. A field moved on one side only samples
        // garbage with no error anywhere, so it is pinned rather than trusted.
        std.debug.assert(@offsetOf(PushConstants, "camera") == 16);
        std.debug.assert(@offsetOf(PushConstants, "parallax") == 40);
        std.debug.assert(@offsetOf(PushConstants, "tint") == 48);
        std.debug.assert(@offsetOf(PushConstants, "flags") == 68);
        std.debug.assert(@sizeOf(PushConstants) == 72);
    }
};

pub fn init(allocator: std.mem.Allocator, gpu: Gpu.Context, target: *const SceneTarget, desc: Desc) !BackgroundPass {
    // `repeat` on both axes — the reason this pass has a table of its own. A band that does not
    // repeat vertically is cut off in the shader rather than by clamping, which would smear its
    // edge row across the rest of the screen.
    const textures = try TextureTable.init(gpu, desc.max_textures, .{
        .min_filter = desc.filter,
        .mag_filter = desc.filter,
    });
    errdefer textures.deinit(gpu);

    const pipeline_layout = try gpu.createPipelineLayout(.{
        .shader_data_layouts = &.{textures.layout},
        .shader_constants = &.{.{
            .offset = 0,
            .size = @sizeOf(PushConstants),
            .visibility = .{ .fragment = true },
        }},
    });
    errdefer gpu.destroyPipelineLayout(pipeline_layout);

    const pipeline = try createPipeline(gpu, target, pipeline_layout);
    errdefer gpu.destroyPipeline(pipeline);

    return .{
        .allocator = allocator,
        .gpu = gpu,
        .target = target,
        .clear_color = desc.clear_color,
        .textures = textures,
        .pipeline_layout = pipeline_layout,
        .pipeline = pipeline,
    };
}

pub fn deinit(self: *BackgroundPass) void {
    self.layers.deinit(self.allocator);
    self.texture_slots.deinit(self.allocator);
    self.gpu.destroyPipeline(self.pipeline);
    self.gpu.destroyPipelineLayout(self.pipeline_layout);
    self.textures.deinit(self.gpu);
}

/// Records a layer for the next `render`, in front of the ones already recorded.
pub fn draw(self: *BackgroundPass, layer: Layer) !void {
    try self.layers.append(self.allocator, layer);
}

/// Clears the scene's colour and draws this frame's layers, back first.
pub fn render(self: *BackgroundPass, frame: Frame, camera: OrthographicCamera) !void {
    // Every path: a layer surviving into the next frame would draw twice, then keep accumulating.
    defer self.layers.clearRetainingCapacity();

    // Nothing to clear and nothing to draw: no pass at all, rather than an empty one.
    if (self.clear_color == null and self.layers.items.len == 0) return;

    const cmd_buffer = try frame.commandBuffer();
    try cmd_buffer.beginRenderPass(.{
        .color_attachments = &.{.{ .target = self.target.colorTarget(), .clear_value = self.clear_color }},
        // No depth: a background is behind everything by construction, and the sprites' pass clears
        // depth for itself.
        .depth_stencil_attachment = null,
        .size = self.target.size(),
    });
    defer cmd_buffer.endRenderPass();

    if (self.layers.items.len == 0) return;

    try cmd_buffer.bindPipeline(self.pipeline);
    try cmd_buffer.bindShaderData(self.pipeline_layout, 0, self.textures.set);

    const view = ndcToWorld(camera, self.target.size());
    for (self.layers.items) |layer| {
        const constants = PushConstants{
            .ndc_x = view.x,
            .ndc_y = view.y,
            .camera = view.origin,
            .offset = .{ layer.offset.x, layer.offset.y },
            .tile_size = .{ layer.tile_size.x, layer.tile_size.y },
            .parallax = .{ layer.parallax.x, layer.parallax.y },
            .tint = .{ layer.tint.x, layer.tint.y, layer.tint.z, layer.tint.w },
            .texture_index = try self.texture_slots.index(self.allocator, self.gpu, self.textures, layer.texture),
            .flags = if (layer.repeat_y) PushConstants.repeat_y_bit else 0,
        };
        try cmd_buffer.setShaderConstants(self.pipeline_layout, 0, std.mem.asBytes(&constants));
        // Three vertices, no buffers: `fullscreen.vert`'s triangle, shared with `FullscreenPass`.
        try cmd_buffer.draw(3, 1, 0, 0);
    }
}

const NdcToWorld = struct { x: [2]f32, y: [2]f32, origin: [2]f32 };

/// The camera's NDC → world map as an affine: `world = origin + ndc.x * x + ndc.y * y`. The same
/// steps as `Orthographic.screenToWorld` — NDC to view space, undoing the projection's Y negation,
/// then through `world_matrix` — taken once per frame so the shader does two multiply-adds a pixel.
/// `origin` is the camera's position, which is also what parallax is measured against.
fn ndcToWorld(camera: OrthographicCamera, target_size: math.Size2Du) NdcToWorld {
    const extent = camera.visibleExtent(target_size);
    const half_width = extent.width * 0.5;
    const half_height = extent.height * 0.5;
    const m = camera.worldMatrix();
    return .{
        .x = .{ m[0][0] * half_width, m[0][1] * half_width },
        // NDC y = -1 is the top of the target, and world +y is up.
        .y = .{ -m[1][0] * half_height, -m[1][1] * half_height },
        .origin = .{ m[3][0], m[3][1] },
    };
}

fn createPipeline(gpu: Gpu.Context, target: *const SceneTarget, pipeline_layout: Gpu.PipelineLayout.Handle) !Gpu.Pipeline.Handle {
    const vertex_shader_code: []const u32 = @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("fullscreen_vert_shader")));
    const fragment_shader_code: []const u32 = @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile("background_frag_shader")));
    return gpu.createGraphicsPipeline(.{
        .layout = pipeline_layout,
        .color_formats = &.{target.desc.color_format},
        .depth_format = null,
        .depth_state = null,
        // Layers composite over the clear and over each other: a hill's transparent sky lets the
        // farther layer through.
        .blend = .alpha,
        .vertex_shader = .{ .code = vertex_shader_code },
        .fragment_shader = .{ .code = fragment_shader_code },
        .vertex_layout = .{ .stride = 0, .attributes = &.{} },
    });
}

test "the NDC map sends the corners to the camera's visible rectangle" {
    // An unrotated camera at (3, -2), 10 px per unit on a 200 x 100 target: 20 x 10 units visible.
    var camera = OrthographicCamera.init(.{ .projection = .{ .fixed_scale = 10 } });
    camera.setTransform(.{ .translation = .{ .x = 3, .y = -2, .z = 0 }, .scale = .{ .x = 1, .y = 1 }, .rotation = 0 });
    const size = math.Size2Du{ .width = 200, .height = 100 };
    const map = ndcToWorld(camera, size);

    // NDC (-1, -1) is the top-left pixel; it must agree with `screenToWorld` of pixel (0, 0).
    const top_left = camera.screenToWorld(.{ .x = 0, .y = 0 }, size);
    try std.testing.expectApproxEqAbs(top_left.x, map.origin[0] - map.x[0] - map.y[0], 1e-5);
    try std.testing.expectApproxEqAbs(top_left.y, map.origin[1] - map.x[1] - map.y[1], 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, -7), top_left.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 3), top_left.y, 1e-5);

    const bottom_right = camera.screenToWorld(.{ .x = 200, .y = 100 }, size);
    try std.testing.expectApproxEqAbs(bottom_right.x, map.origin[0] + map.x[0] + map.y[0], 1e-5);
    try std.testing.expectApproxEqAbs(bottom_right.y, map.origin[1] + map.x[1] + map.y[1], 1e-5);
}

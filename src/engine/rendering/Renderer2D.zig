const std = @import("std");
const math = @import("math");
const core = @import("core");

const Gpu = core.Gpu;
const rendering = core.rendering;
const Frame = rendering.Frame;
const BackgroundPass = @import("BackgroundPass.zig");
const BatchRenderer = @import("BatchRenderer.zig");
const FullscreenPass = @import("FullscreenPass.zig");
const SceneTarget = @import("SceneTarget.zig");
const Orthographic = @import("../camera/Orthographic.zig");

const Renderer2D = @This();

/// The engine's 2D renderer: a scene drawn as background layers, then depth-sorted sprites, then
/// copied to an output.
///
/// **It owns the chain, so the order is decided once.** The background clears the scene and draws
/// first; the sprites load what it drew and clear depth; the blit samples the result. Each piece is
/// correct alone, and the chain is only correct with every clear and load agreeing — which used to
/// be the app's to get right, and is now this type's.
///
/// **The pieces stay public and usable without it.** `SceneTarget`, `BackgroundPass`,
/// `BatchRenderer` and `FullscreenPass` are exported, and a game that wants two sprite passes on one
/// depth buffer, a post-process, or a pass of its own between these builds its own chain from them.
/// Folding them in privately would make the common case one call and every other case impossible.
/// The golden test drives both: this type, and `BatchRenderer` on its own.
///
/// **Heap-allocated, by `create`,** because `BatchRenderer` and `BackgroundPass` each hold a
/// `*const SceneTarget` into this struct.
allocator: std.mem.Allocator,
/// Where the scene ends up: a window's surface, or an offscreen target.
output: rendering.RenderTarget,
scene: SceneTarget,
background: BackgroundPass,
sprites: BatchRenderer,
blit: FullscreenPass,

/// Everything about the renderer except where it draws and how large the scene is.
pub const Options = struct {
    /// Linear fp16 by default, deliberately independent of the output — see `SceneTarget.Desc`.
    color_format: Gpu.Format.Color = .r16g16b16a16_sfloat,
    /// `null` for a scene with no depth test. The default is what the sprites' farthest-first sort
    /// with `.less_or_equal` is designed around.
    depth_format: ?Gpu.Format.Depth = .d32_sfloat,
    /// What shows wherever no background layer covers.
    clear_color: rendering.RenderPass.ColorClearValue = .{ .float = .{ 0.1, 0.1, 0.1, 1.0 } },
    /// For sprites and background alike: `.nearest` for pixel art. One setting, because a game whose
    /// sprites are pixel art has pixel-art backgrounds; a renderer mixing the two builds its own chain.
    filter: Gpu.Sampler.Filter = .linear,
    /// See `BatchRenderer.Desc`.
    max_quads: u32 = 1024,
    max_textures: u32 = 4096,
    /// See `BackgroundPass.Desc`.
    max_background_textures: u32 = 64,
};

pub fn create(
    allocator: std.mem.Allocator,
    gpu: Gpu.Context,
    output: rendering.RenderTarget,
    size: math.Size2Du,
    options: Options,
) !*Renderer2D {
    const self = try allocator.create(Renderer2D);
    errdefer allocator.destroy(self);
    self.allocator = allocator;
    self.output = output;

    self.scene = try SceneTarget.init(gpu, .{
        .size = size,
        .color_format = options.color_format,
        .depth_format = options.depth_format,
    });
    errdefer self.scene.deinit();

    // The first pass into the scene, so it is the one that clears.
    self.background = try BackgroundPass.init(allocator, gpu, &self.scene, .{
        .max_textures = options.max_background_textures,
        .filter = options.filter,
        .clear_color = options.clear_color,
    });
    errdefer self.background.deinit();

    // Loads what the background drew; clears only depth.
    self.sprites = try BatchRenderer.init(allocator, gpu, &self.scene, .{
        .max_quads = options.max_quads,
        .max_textures = options.max_textures,
        .filter = options.filter,
        .clear_color = null,
    });
    errdefer self.sprites.deinit();

    self.blit = try FullscreenPass.init(gpu, output);
    return self;
}

/// In reverse: the passes before the images they use.
pub fn destroy(self: *Renderer2D) void {
    self.blit.deinit();
    self.sprites.deinit();
    self.background.deinit();
    self.scene.deinit();
    self.allocator.destroy(self);
}

/// Record a sprite for this frame. See `BatchRenderer.draw`.
pub fn draw(self: *Renderer2D, quad: BatchRenderer.Quad) !void {
    try self.sprites.draw(quad);
}

/// Record a background layer for this frame, in front of the layers already recorded. See
/// `BackgroundPass.Layer`.
pub fn drawBackground(self: *Renderer2D, layer: BackgroundPass.Layer) !void {
    try self.background.draw(layer);
}

/// Draw this frame's background and sprites through `camera`, and copy the result to the output.
///
/// Anything recorded into `frame` after this lands on top — the runtime submits command buffers in
/// the order they were vended — which is where an overlay (a debug UI, an editor) draws to `output`.
pub fn render(self: *Renderer2D, frame: Frame, camera: Orthographic) !void {
    // Each records its own command buffer, and the order is the dependency: the sprites composite
    // over the background, and the blit samples both.
    try self.background.render(frame, camera);
    try self.sprites.render(frame, camera);
    try self.blit.render(frame, &self.scene);
}

/// Recreate the scene's images at `size`. Formats are kept, so no pipeline needs rebuilding. The
/// output is not this type's to resize: a surface belongs to whoever created it — `WindowView`.
pub fn resize(self: *Renderer2D, size: math.Size2Du) !void {
    try self.scene.resize(size);
}

/// The scene's size in pixels — what the camera's screen/world conversions take.
pub fn sceneSize(self: *const Renderer2D) math.Size2Du {
    return self.scene.size();
}

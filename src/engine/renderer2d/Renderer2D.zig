const std = @import("std");
const math = @import("math");
const core = @import("core");

const Gpu = core.Gpu;
const rendering = core.rendering;
const Frame = rendering.Frame;
const BackgroundPass = @import("BackgroundPass.zig");
const SpritePass = @import("SpritePass.zig");
const BlitPass = @import("BlitPass.zig");
const SceneImages = @import("SceneImages.zig");
const Orthographic = @import("../camera/Orthographic.zig");
const Environment = @import("light/Environment.zig");
const LightPass = @import("light/LightPass.zig");
const BloomPass = @import("light/BloomPass.zig");

const Renderer2D = @This();

/// The engine's 2D renderer: a frame drawn as background layers, then depth-sorted sprites, into
/// scene images it owns, then copied to whatever output it is handed.
///
/// **It owns the whole chain, privately.** The background clears the scene and draws first; the
/// sprites load what it drew and clear depth; the blit samples the result into the output. Each pass
/// is correct only with every clear and load agreeing, which is why none of them is public: they
/// exist to make this frame, and an app wanting a different frame is a different renderer, built on
/// the same interface (the device's global tables, `Frame`, `CommandBuffer`).
///
/// **It is handed its output each frame and sizes itself from it.** A window's surface, an editor
/// viewport's offscreen image — `render` takes a `RenderTarget`, and the scene images are recreated
/// at that target's size whenever it changes. So there is no `resize` to call and no event to
/// forward: a window resize and a docked viewport being dragged are the same case. The renderer knows
/// nothing of windows; the runtime keeps a surface its window's size.
///
/// A plain value: nothing points into it, since the passes take the scene images per call.
allocator: std.mem.Allocator,
gpu: Gpu.Context,
formats: SceneImages.Formats,
/// Created at the first `render`, at the output's size, and recreated when that changes.
scene: ?SceneImages = null,
/// How the scene is lit and tonemapped — an app's to set, usually from its scene
/// (`scene.findEnvironment`). Every default draws exactly as an unlit renderer.
environment: Environment = .{},
/// The light the scene is multiplied by: the ambient, and every light added. Made the first time a
/// frame is lit, at the scene's size, and remade with it — an unlit renderer never has one.
light_image: ?LightImage = null,
background: BackgroundPass,
sprites: SpritePass,
blit: BlitPass,
/// The frame's lights, drawn into `light_image` when the environment has an ambient.
lights: LightPass,
/// The environment's bloom, its chain made the first time a frame blooms.
bloom: BloomPass,
/// The screen layer: quads placed in the output's pixels, drawn onto it after the blit — a HUD. A
/// second sprite pass, not a second `render` of the first, since a pass renders once a frame (its
/// buffer is written from the start each time). Display-referred: it skips the scene, so nothing done
/// to the scene in the blit reaches it.
screen: SpritePass,

/// A sprite: what `draw` takes. See `SpritePass.Quad`.
pub const Quad = SpritePass.Quad;
/// A tiled, parallax-scrolled background layer: what `drawBackground` takes. See
/// `BackgroundPass.Layer`.
pub const BackgroundLayer = BackgroundPass.Layer;
/// A point light: what `drawLight` takes. See `light/LightPass.zig`.
pub const PointLight = LightPass.PointLight;
/// Lines, polylines and arrows at one width and depth, drawn as solid quads: what `lines` returns.
/// See `Lines.zig`.
pub const Lines = @import("Lines.zig");

pub const Options = struct {
    /// The scene images' formats. Linear fp16 and depth by default — see `SceneImages.Formats`.
    formats: SceneImages.Formats = .{},
    /// What shows wherever no background layer covers.
    clear_color: rendering.RenderPass.ColorClearValue = .{ .float = .{ 0.1, 0.1, 0.1, 1.0 } },
    /// The sprite buffer's starting capacity; it grows. See `SpritePass.Desc`.
    max_quads: u32 = 1024,
};

pub fn init(allocator: std.mem.Allocator, gpu: Gpu.Context, options: Options) !Renderer2D {
    // The first pass into the scene, so it is the one that clears.
    var background = try BackgroundPass.init(allocator, gpu, options.formats, .{
        .clear_color = options.clear_color,
    });
    errdefer background.deinit();

    // Loads what the background drew; clears only depth.
    var sprites = try SpritePass.init(allocator, gpu, .{
        .max_quads = options.max_quads,
        .clear_color = null,
    });
    errdefer sprites.deinit();

    // Over what the blit wrote: it loads the output and has no depth. A HUD is a handful of quads, and
    // the buffer grows if one is not.
    var screen = try SpritePass.init(allocator, gpu, .{ .max_quads = 64, .clear_color = null });
    errdefer screen.deinit();

    var blit = try BlitPass.init(allocator, gpu);
    errdefer blit.deinit();

    var lights = try LightPass.init(allocator, gpu);
    errdefer lights.deinit();

    var bloom = try BloomPass.init(allocator, gpu);
    errdefer bloom.deinit();

    return .{
        .allocator = allocator,
        .gpu = gpu,
        .formats = options.formats,
        .background = background,
        .sprites = sprites,
        .blit = blit,
        .screen = screen,
        .lights = lights,
        .bloom = bloom,
    };
}

/// In reverse: the passes before the images they use.
pub fn deinit(self: *Renderer2D) void {
    self.bloom.deinit();
    self.lights.deinit();
    if (self.light_image) |image| self.gpu.destroyOffscreenTarget(image.target);
    self.screen.deinit();
    self.blit.deinit();
    self.sprites.deinit();
    self.background.deinit();
    if (self.scene) |scene| scene.destroy(self.gpu);
}

/// Record a sprite for the next `render`. Immediate: nothing is kept past it.
pub fn draw(self: *Renderer2D, quad: Quad) !void {
    try self.sprites.draw(quad);
}

/// Record a light for the next `render`. It lights only a frame whose environment has an ambient; an
/// unlit frame drops it.
pub fn drawLight(self: *Renderer2D, light: PointLight) !void {
    try self.lights.draw(light);
}

/// Record a quad for the next `render`'s screen layer: placed in pixels of the output, from its
/// bottom-left corner with y up — the world's orientation, so sprites and text are placed alike —
/// drawn over everything the camera sees, whatever the camera does. `translation.z` and `sort_order`
/// order screen quads among themselves, farthest first, as in the world; there is no depth test.
/// `renderer2d.screen` places things against the output's corners and edges.
pub fn drawScreen(self: *Renderer2D, quad: Quad) !void {
    try self.screen.draw(quad);
}

/// Lines drawn through this renderer at `style`'s width and depth — for the frame being recorded, as
/// `draw` is.
pub fn lines(self: *Renderer2D, style: Lines.Style) Lines {
    return .{ .renderer = self, .style = style };
}

/// Record a background layer for the next `render`, in front of the layers already recorded.
pub fn drawBackground(self: *Renderer2D, layer: BackgroundLayer) !void {
    try self.background.draw(layer);
}

/// Draw this frame's background and sprites through `camera` and copy the result to `output`.
///
/// Anything recorded into `frame` after this lands on top — the runtime submits command buffers in
/// the order they were vended — which is where an overlay (a debug UI, an editor) draws to the same
/// output.
///
/// An output with no area (a minimised window) draws nothing, and the recorded draws are dropped
/// with the frame as they would have been after drawing.
pub fn render(self: *Renderer2D, frame: Frame, camera: Orthographic, output: rendering.RenderTarget) !void {
    const size = try output.getSize(self.gpu);
    if (size.width == 0 or size.height == 0) {
        self.background.discard();
        self.sprites.discard();
        self.screen.discard();
        self.lights.discard();
        return;
    }
    const scene = try self.sceneAt(size);

    // Each records its own command buffer, and the order is the dependency: the sprites composite
    // over the background, the blit samples both, and the screen layer lands on what the blit wrote.
    try self.background.render(frame, camera, scene);
    try self.sprites.render(frame, camera, .{
        .color = scene.colorTarget(),
        .color_format = self.formats.color,
        .depth = scene.depthTarget(),
        .depth_format = self.formats.depth,
        .mask = .{ .offscreen = scene.mask },
        .size = scene.size,
    });
    // Lit, the scene is multiplied by a light image the post pass samples; unlit, there is none.
    const light: ?Gpu.OffscreenTarget.Handle = if (self.environment.ambient) |ambient| lit: {
        const image = try self.lightImageAt(size);
        try self.lights.render(frame, camera, image, size, ambient);
        break :lit image;
    } else unlit: {
        self.lights.discard();
        break :unlit null;
    };
    // Bloom reads the lit scene, so it follows the light; the post pass adds it before exposure.
    const bloom: ?BlitPass.Bloom = if (self.environment.bloom) |settings| .{
        .image = try self.bloom.render(frame, scene, light, settings.threshold),
        .intensity = settings.intensity,
    } else null;
    try self.blit.render(frame, scene, output, self.environment, light, bloom);
    const output_format = switch (try output.getFormat(self.gpu)) {
        .color => |color| color,
        else => return error.UnsupportedRenderTargetFormat,
    };
    try self.screen.render(frame, makeScreenCamera(size), .{
        .color = output,
        .color_format = output_format,
        .size = size,
        // An sRGB output encodes on write, as the blit relies on; any other must be encoded here.
        .encode_srgb = !output_format.isSrgb(),
    });
}

/// The screen layer's view: one unit a pixel, centred on the output's middle, so its bottom-left
/// corner is the origin and y is up.
fn makeScreenCamera(size: math.Size2Du) Orthographic {
    var view = Orthographic.init(.{ .projection = .{ .fixed_scale = 1 } });
    view.setTransform(.{
        .translation = .{ .x = @as(f32, @floatFromInt(size.width)) / 2, .y = @as(f32, @floatFromInt(size.height)) / 2, .z = 0 },
        .scale = .{ .x = 1, .y = 1 },
        .rotation = 0,
    });
    return view;
}

const LightImage = struct {
    target: Gpu.OffscreenTarget.Handle,
    size: math.Size2Du,
};

/// The light image at `size`, made or remade as the scene images are.
fn lightImageAt(self: *Renderer2D, size: math.Size2Du) !Gpu.OffscreenTarget.Handle {
    if (self.light_image) |image| {
        if (image.size.width == size.width and image.size.height == size.height) return image.target;
    }
    const replacement = try self.gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = LightPass.image_format }, .sampled = true });
    if (self.light_image) |old| self.gpu.destroyOffscreenTarget(old.target);
    self.light_image = .{ .target = replacement, .size = size };
    return replacement;
}

/// The scene images at `size`, recreating them if the output has changed size.
///
/// The replacements are built before the old pair is destroyed, so a failure leaves the renderer
/// able to draw at the old size. Destroying waits for the device (frames in flight still read the
/// old images), which is affordable because sizes change on a resize, not per frame.
fn sceneAt(self: *Renderer2D, size: math.Size2Du) !SceneImages {
    if (self.scene) |scene| {
        if (scene.size.width == size.width and scene.size.height == size.height) return scene;
    }
    const replacement = try SceneImages.create(self.gpu, size, self.formats);
    if (self.scene) |old| old.destroy(self.gpu);
    self.scene = replacement;
    return replacement;
}

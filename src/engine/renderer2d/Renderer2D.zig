//! The engine's 2D renderer: a frame drawn as tiled background layers, then depth-sorted sprites,
//! into scene images it owns; lit, bloomed and tonemapped onto whatever output it is handed; then a
//! screen layer over that, in the output's pixels.
//!
//! **Immediate.** Each frame, record what to draw — `drawBackground`, `draw` (sprites, tiles, text
//! glyphs), `lines`, `drawLight`, `drawScreen` — then call `render` once. `render` draws what was
//! recorded and forgets it; nothing is kept from one frame to the next, so whoever owns the entities
//! keeps their quads and hands them over again.
//!
//! **Handed its output each frame.** `render` takes any `RenderTarget` — a window's surface, an
//! offscreen image — and the renderer sizes its scene images to it, recreating them when it changes.
//! There is no `resize` to call and no event to forward. The world is placed by the `Orthographic`
//! camera passed to `render`, in world units with y up; the screen layer by the output's pixels.
//!
//! **How a scene is lit is `environment`**, which an app sets, usually from its scene
//! (`scene.Settings.environment`); at its defaults the frame is drawn unlit and untonemapped.
//!
//! A plain value (`init`/`deinit`); nothing points into it. Its passes are private: an app wanting a
//! different frame writes a different renderer on the same interfaces (`Gpu.Context`, `Frame`,
//! `CommandBuffer`).

const std = @import("std");
const math = @import("math");
const core = @import("core");

const Gpu = core.Gpu;
const rendering = core.rendering;
const Frame = rendering.Frame;
const BackgroundPass = @import("BackgroundPass.zig");
const SpritePass = @import("SpritePass.zig");
const PostPass = @import("PostPass.zig");
const SceneImages = @import("SceneImages.zig");
const Orthographic = @import("../camera/Orthographic.zig");
const Environment = @import("light/Environment.zig");
const LightPass = @import("LightPass.zig");
const BloomPass = @import("BloomPass.zig");
const screen_space = @import("screen/screen.zig");

const Renderer2D = @This();

allocator: std.mem.Allocator,
gpu: Gpu.Context,
formats: SceneImages.Formats,
/// Created at the first `render`, at the output's size, and recreated when that changes.
scene: ?SceneImages = null,
/// How the scene is lit and tonemapped — an app's to set, usually from its scene
/// (`scene.Settings.environment`). The defaults draw the scene unlit, exactly.
environment: Environment = .{},
/// What shows wherever no background layer covers, linear — an app's to set, usually from its scene
/// (`scene.Settings.clear_color`), and read at every `render`.
clear_color: math.Color = .{ .r = 0.1, .g = 0.1, .b = 0.1, .a = 1 },
/// The light the scene is multiplied by: the ambient, and every light added. Made the first time a
/// frame is lit, at the scene's size, and remade with it — an unlit renderer never has one.
light_image: ?LightImage = null,
background: BackgroundPass,
sprites: SpritePass,
post: PostPass,
/// The frame's lights, drawn into `light_image` when the environment has an ambient.
lights: LightPass,
/// The environment's bloom, its chain made the first time a frame blooms.
bloom: BloomPass,
/// The screen layer: quads placed in the output's pixels, drawn onto it after the post pass — a HUD.
/// Nothing the post pass does to the scene — light, bloom, exposure, the tonemap — reaches it.
// A second pass, not a second `render` of `sprites`: a pass writes its frame slot's buffer from the
// start each time, so it renders once a frame.
screen: SpritePass,

/// A textured, solid or distance-field quad: what `draw` and `drawScreen` take.
pub const Quad = SpritePass.Quad;
/// A tiled, parallax-scrolled background layer: what `drawBackground` takes.
pub const BackgroundLayer = BackgroundPass.Layer;
/// A point light in the world: what `drawLight` takes, usually made by `light.Light.placeAt`.
pub const PointLight = LightPass.PointLight;
/// Lines, polylines and arrows at one width and depth, drawn as solid quads: what `lines` returns.
pub const Lines = @import("Lines.zig");

pub const Options = struct {
    /// The scene images' formats: linear `r16g16b16a16_sfloat` colour and a depth buffer by default.
    formats: SceneImages.Formats = .{},
    /// The sprite buffer's starting capacity, in quads. It doubles whenever a frame needs more.
    max_quads: u32 = 1024,
};

pub fn init(allocator: std.mem.Allocator, gpu: Gpu.Context, options: Options) !Renderer2D {
    // The first pass into the scene, so it is the one that clears.
    // Cleared to `clear_color`, set at each `render`.
    var background = try BackgroundPass.init(allocator, gpu, options.formats, .{
        .clear_color = .{ .float = .{ 0, 0, 0, 1 } },
    });
    errdefer background.deinit();

    // Loads what the background drew; clears only depth.
    var sprites = try SpritePass.init(allocator, gpu, .{
        .max_quads = options.max_quads,
        .clear_color = null,
    });
    errdefer sprites.deinit();

    // Over what the post pass wrote: it loads the output and has no depth. A HUD is a handful of
    // quads, and the buffer grows if one is not.
    var screen = try SpritePass.init(allocator, gpu, .{ .max_quads = 64, .clear_color = null });
    errdefer screen.deinit();

    var post = try PostPass.init(allocator, gpu);
    errdefer post.deinit();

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
        .post = post,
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
    self.post.deinit();
    self.sprites.deinit();
    self.background.deinit();
    if (self.scene) |scene| scene.destroy(self.gpu);
}

/// Record a quad for the next `render`, in the world. Nothing is kept past that `render`.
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

/// Lines drawn through this renderer at `style`'s width and depth, recorded for the next `render`
/// as `draw` records quads.
pub fn lines(self: *Renderer2D, style: Lines.Style) Lines {
    return .{ .renderer = self, .style = style };
}

/// Record a background layer for the next `render`, in front of the layers already recorded and
/// behind every quad.
pub fn drawBackground(self: *Renderer2D, layer: BackgroundLayer) !void {
    try self.background.draw(layer);
}

/// Draw this frame's background, sprites and lights through `camera`, onto `output`, and the screen
/// layer over it.
///
/// Anything recorded into `frame` after this lands on top — command buffers are submitted in the
/// order they were vended — which is how an overlay (a debug UI) draws to the same output.
///
/// What was recorded is dropped on every path, as after drawing: an output with no area (a
/// minimised window) draws nothing, and a frame that fails leaves nothing for the next.
pub fn render(self: *Renderer2D, frame: Frame, camera: Orthographic, output: rendering.RenderTarget) !void {
    // A pass that rendered has forgotten its draws already; one that never ran would keep them, and
    // the next frame would draw them again beside its own.
    defer self.discard();

    const size = try output.getSize(self.gpu);
    if (size.width == 0 or size.height == 0) return;
    const scene = try self.fitScene(size);

    // Each records its own command buffer, and the order is the dependency: the sprites composite
    // over the background, the lights and bloom read the scene, the post pass samples them all, and
    // the screen layer lands on what it wrote.
    self.background.clear_color = .{ .float = self.clear_color.toArray() };
    try self.background.render(frame, camera, scene);
    try self.sprites.render(frame, camera, .{
        .color = scene.colorTarget(),
        .color_format = self.formats.color,
        .depth = scene.depthTarget(),
        .depth_format = self.formats.depth,
        .lit = .{ .mask = .{ .offscreen = scene.mask }, .normals = .{ .offscreen = scene.normals } },
        .size = scene.size,
    });
    // Lit, the scene is multiplied by a light image the post pass samples; unlit, there is none.
    const light: ?Gpu.OffscreenTarget.Handle = if (self.environment.ambient) |ambient| lit: {
        const image = try self.fitLightImage(size);
        try self.lights.render(frame, camera, image, scene.normals, size, ambient);
        break :lit image;
    } else null;
    // Bloom reads the lit scene, so it follows the light; the post pass adds it before exposure.
    const bloom: ?PostPass.Bloom = if (self.environment.bloom) |settings| .{
        .image = try self.bloom.render(frame, scene, light, settings.threshold),
        .intensity = settings.intensity,
    } else null;
    const output_format = switch (try output.getFormat(self.gpu)) {
        .color => |color| color,
        else => return error.UnsupportedRenderTargetFormat,
    };
    try self.post.render(frame, scene, output, output_format, self.environment, light, bloom);
    try self.screen.render(frame, screen_space.makeCamera(size), .{
        .color = output,
        .color_format = output_format,
        .size = size,
        // An sRGB output encodes on write, as the post pass relies on; any other must be encoded here.
        .encode_srgb = !output_format.isSrgb(),
    });
}

/// Drops what every pass has recorded.
fn discard(self: *Renderer2D) void {
    self.background.discard();
    self.sprites.discard();
    self.lights.discard();
    self.screen.discard();
}

const LightImage = struct {
    target: Gpu.OffscreenTarget.Handle,
    size: math.Size2Du,
};

/// The light image at `size`, made or remade as the scene images are.
fn fitLightImage(self: *Renderer2D, size: math.Size2Du) !Gpu.OffscreenTarget.Handle {
    if (self.light_image) |image| {
        if (image.size.eql(size)) return image.target;
    }
    const replacement = try self.gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = LightPass.image_format }, .sampled = true });
    if (self.light_image) |old| self.gpu.destroyOffscreenTarget(old.target);
    self.light_image = .{ .target = replacement, .size = size };
    return replacement;
}

/// The scene images at `size`, recreating them if the output has changed size.
// The replacements are built before the old ones are destroyed, so a failure leaves the renderer
// drawing at the old size. Destroying waits for the device: affordable on a resize, never per frame.
fn fitScene(self: *Renderer2D, size: math.Size2Du) !SceneImages {
    if (self.scene) |scene| {
        if (scene.size.eql(size)) return scene;
    }
    const replacement = try SceneImages.create(self.gpu, size, self.formats);
    if (self.scene) |old| old.destroy(self.gpu);
    self.scene = replacement;
    return replacement;
}

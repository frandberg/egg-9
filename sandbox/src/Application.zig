const std = @import("std");
const engine = @import("egg-9");
const math = engine.math;
const asset_names = @import("asset_names");

const Event = engine.WindowSystem.Event;

const WindowHandle = engine.WindowSystem.WindowHandle;
const SurfaceHandle = engine.Graphics.SurfaceHandle;
const Frame = engine.Frame;
const BufferHandle = engine.Graphics.Buffer.Handle;
const PipelineLayoutHandle = engine.Graphics.PipelineLayout.Handle;
const PipelineHandle = engine.Graphics.Pipeline.Handle;
const SamplerHandle = engine.Graphics.Sampler.Handle;
const ShaderDataLayoutHandle = engine.Graphics.ShaderData.LayoutHandle;
const ShaderDataSetHandle = engine.Graphics.ShaderData.SetHandle;

const Application = @This();

pub const config = engine.Application.Config{
    .window_system = .{ .glfw = .{} },
    .graphics = .{ .vulkan = .{ .enable_rendering = true, .enable_presentation = true } },
};

const RuntimeContext = engine.Application.RuntimeContext(config);

allocator: std.mem.Allocator,
runtime_ctx: RuntimeContext,
window_handle: WindowHandle,
surface_handle: SurfaceHandle,
depth_target: engine.Graphics.OffscreenTarget.Handle,
/// The scene is drawn here, then sampled by `composite_renderer` onto the surface.
scene_target: engine.Graphics.OffscreenTarget.Handle,

camera: engine.camera.Orthographic,
/// Kept alongside the camera because `Orthographic` stores derived matrices, not the transform.
camera_transform: math.Transform2D,
/// The composite pass is a blit, so it gets its own camera. Sharing the scene camera would make the
/// full-screen quad shrink whenever the scene zoomed out.
composite_camera: engine.camera.Orthographic,
scene_renderer: engine.BatchRenderer,
composite_renderer: engine.BatchRenderer,
texture_handle: engine.Asset.TextureHandle,
alpha_texture_handle: engine.Asset.TextureHandle,

const log = std.log.scoped(.sandbox);

const window_spec = engine.WindowSystem.WindowSpec{
    .size = .{
        .width = 600,
        .height = 600,
    },
    .title = "sandbox",
};

pub fn onInit(ctx: *RuntimeContext) !Application {
    var runtime_ctx = ctx.*;
    const window_handle = try runtime_ctx.windowSystem().createWindow(window_spec);
    errdefer runtime_ctx.windowSystem().destroyWindow(window_handle);

    const surface_handle = try runtime_ctx.present().createSurfaceForWindow(window_handle);
    errdefer runtime_ctx.present().destroySurface(surface_handle);

    const camera_transform = math.Transform.Transform2D{
        .translation = math.Vec3f{ .x = 0, .y = 0, .z = 0 },
        .rotation = 0,
        .scale = math.Vec2f{ .x = 1.0, .y = 1.0 },
    };
    // `fixed_scale`, so resizing the window reveals more or less of the scene and never changes how
    // large a quad appears. The composite camera below deliberately uses the other convention.
    const camera = engine.camera.Orthographic.init(engine.camera.Orthographic.Desc{
        .projection = .{ .fixed_scale = default_pixels_per_unit },
        .near = 0.0,
        .far = 1.0,
        .transform = camera_transform,
    });

    // The asset manager belongs to the runtime; the app only names what it wants. The name comes
    // from `asset_names`, generated from registry.json, so renaming or removing the asset breaks
    // the build instead of failing at run time. Loading happens on first use, so this one call
    // reads the manifest entry, decodes the PNG and uploads it.
    const texture_handle = asset_names.test_texture;
    try runtime_ctx.assets().loadTexture(texture_handle);
    errdefer runtime_ctx.assets().unload(.{ .texture = texture_handle });

    const alpha_texture_handle = asset_names.test_alpha_texture;
    try runtime_ctx.assets().loadTexture(alpha_texture_handle);
    errdefer runtime_ctx.assets().unload(.{ .texture = alpha_texture_handle });
    // The copy runs on the transfer queue, so the texture is not resident the moment `loadTexture`
    // returns. Blocking is fine here — this is startup, not a frame. A system that loads while
    // rendering should poll `texture()` and draw a placeholder instead.
    try runtime_ctx.assets().waitUntilResident(texture_handle);
    try runtime_ctx.assets().waitUntilResident(alpha_texture_handle);
    // Resolved once here because `BatchRenderer.Quad` holds a *resource* handle and quads are added
    // up front. Systems that want to stay unloadable hold the asset handle and resolve per use.
    const texture = runtime_ctx.assets().texture(texture_handle) orelse return error.AssetNotLoaded;
    const alpha_texture = runtime_ctx.assets().texture(alpha_texture_handle) orelse return error.AssetNotLoaded;

    const depth_target = try runtime_ctx.graphics().createOffscreenTarget(.{
        .size = window_spec.size,
        .format = .{ .depth = .d32_sfloat },
    });
    errdefer runtime_ctx.graphics().destroyOffscreenTarget(depth_target);

    const surface_format = try runtime_ctx.graphics().surfaceFormat(surface_handle);
    const scene_target = try runtime_ctx.graphics().createOffscreenTarget(.{
        .size = window_spec.size,
        .format = .{ .color = surface_format },
        .sampled = true,
    });
    errdefer runtime_ctx.graphics().destroyOffscreenTarget(scene_target);

    // Pass 1: quads into the offscreen target, depth tested.
    var scene_renderer = try engine.BatchRenderer.init(
        ctx.allocator,
        ctx.graphics(),
        .{ .offscreen = scene_target },
        depth_target,
    );
    errdefer scene_renderer.deinit();

    // Pass 2: one full-screen quad textured with pass 1's output, onto the surface.
    var composite_renderer = try engine.BatchRenderer.init(
        ctx.allocator,
        ctx.graphics(),
        .{ .surface = surface_handle },
        null,
    );
    errdefer composite_renderer.deinit();

    // `fit_height` is what a blit wants: the quad below is sized to the visible extent, and pinning
    // that extent vertically keeps the one constant `fullscreenTransform` has to match.
    const composite_camera = engine.camera.Orthographic.init(.{
        .projection = .{ .fit_height = composite_camera_height },
        .near = 0.0,
        .far = 1.0,
        .transform = .identity,
    });
    try composite_renderer.addQuad(.{
        .transform = fullscreenTransform(window_spec.size).mat4(),
        .texture = .{ .offscreen = scene_target },
    });

    // Three quads, ordered back to front. Blending needs that order: a transparent fragment still
    // writes depth, so a nearer transparent quad drawn *first* would reject whatever is behind it
    // and composite against the clear colour instead. The third quad is what still proves the depth
    // test, since with back-to-front order alone a later draw would win regardless.

    // 1. Farther (z=0.5), opaque, up and to the right. Drawn first so the transparent quad has
    //    something behind it to show through to.
    const far_quad = math.Transform2D{
        .translation = math.Vec3f{ .x = 0.4, .y = 0.4, .z = 0.5 },
        .rotation = 0,
        .scale = math.Vec2f{ .x = 1.0, .y = 1.0 },
    };
    try scene_renderer.addQuad(.{
        .transform = far_quad.mat4(),
        .texture = .{ .texture = texture },
        // The test texture's top-left quadrant is red-dominant in every texel while its bottom-left
        // is white/black/cyan/grey, so this reads unmistakably red when the sub-rect lands right and
        // unmistakably wrong if the V inversion is missed.
        .source = .{
            .origin = .{ .x = 0.0, .y = 0.0 },
            .size = .{ .width = 0.5, .height = 0.5 },
        },
    });

    // 2. Nearest (z=0.0), centred, textured with the alpha ramp: opaque on its left, transparent on
    //    its right, which is exactly where the far quad sits behind it. Seeing the far quad fade in
    //    across that overlap is the evidence that blending reaches the pipeline — a hard edge there
    //    would mean it does not.
    const near_quad = math.Transform2D{
        .translation = math.Vec3f{ .x = 0, .y = 0, .z = 0.0 },
        .rotation = 0,
        .scale = math.Vec2f{ .x = 1.0, .y = 1.0 },
    };
    try scene_renderer.addQuad(.{
        .transform = near_quad.mat4(),
        .texture = .{ .texture = alpha_texture },
    });

    // 3. Farthest (z=0.9), down and to the left, drawn *last*. Draw order alone would put it on top;
    //    it staying behind the other two is the depth test beating draw order.
    const farthest_quad = math.Transform2D{
        .translation = math.Vec3f{ .x = -0.4, .y = -0.4, .z = 0.9 },
        .rotation = 0,
        .scale = math.Vec2f{ .x = 1.0, .y = 1.0 },
    };
    try scene_renderer.addQuad(.{
        .transform = farthest_quad.mat4(),
        .texture = .{ .texture = texture },
        // Tinted green, and the whole texture rather than a sub-rect: the two features are visible
        // independently rather than one masking the other.
        .tint = .{ .x = 0.3, .y = 1.0, .z = 0.3, .w = 1.0 },
    });

    return Application{
        .allocator = ctx.allocator,
        .runtime_ctx = runtime_ctx,
        .surface_handle = surface_handle,
        .depth_target = depth_target,
        .scene_target = scene_target,
        .window_handle = window_handle,
        .camera = camera,
        .camera_transform = camera_transform,
        .composite_camera = composite_camera,
        .scene_renderer = scene_renderer,
        .composite_renderer = composite_renderer,
        .texture_handle = texture_handle,
        .alpha_texture_handle = alpha_texture_handle,
    };
}

pub fn onDeinit(self: *Application) void {
    var runtime_ctx = self.runtime_ctx;
    self.composite_renderer.deinit();
    self.scene_renderer.deinit();
    runtime_ctx.graphics().destroyOffscreenTarget(self.scene_target);
    runtime_ctx.graphics().destroyOffscreenTarget(self.depth_target);
    runtime_ctx.assets().unload(.{ .texture = self.alpha_texture_handle });
    runtime_ctx.assets().unload(.{ .texture = self.texture_handle });
    runtime_ctx.present().destroySurface(self.surface_handle);
    runtime_ctx.windowSystem().destroyWindow(self.window_handle);
}

const composite_camera_height: f32 = 2.0;

/// The transform that makes a quad exactly fill the composite camera's view.
///
/// A constant scale will not do. `Orthographic` widens its visible world extent with the aspect
/// ratio, so a fixed-size quad covers a smaller and smaller fraction of a widening window — it stays
/// a constant number of pixels wide while the window grows, and the scene sampled onto it is
/// squeezed horizontally. The quad has to span the *visible extent*, which depends on the surface.
fn fullscreenTransform(size: math.Size2Du) math.Transform2D {
    const width: f32 = @floatFromInt(size.width);
    const height: f32 = @floatFromInt(size.height);
    const aspect = width / height;

    return .{
        .translation = math.Vec3f{ .x = 0, .y = 0, .z = 0 },
        .rotation = 0,
        .scale = math.Vec2f{
            .x = composite_camera_height * aspect,
            .y = composite_camera_height,
        },
    };
}

const camera_pan_speed: f32 = 2.0;
const camera_zoom_speed: f32 = 0.25;
/// Chosen so the scene starts out framed as it would under `.fit_height = 2.0` at the initial
/// window height, which is what this used to be.
const default_pixels_per_unit: f32 = 300.0;
const min_pixels_per_unit: f32 = 30.0;
const max_pixels_per_unit: f32 = 2400.0;

pub fn onUpdate(self: *Application, time_step: std.Io.Duration) !void {
    const input = self.runtime_ctx.input();
    const nanoseconds: f64 = @floatFromInt(time_step.toNanoseconds());
    const dt: f32 = @floatCast(nanoseconds / std.time.ns_per_s);

    // Held keys, not key events: panning has to continue for as long as the key is down, which is
    // exactly what the polled state is for.
    var pan = math.Vec2f{ .x = 0, .y = 0 };
    if (input.isKeyDown(.a)) pan.x -= 1;
    if (input.isKeyDown(.d)) pan.x += 1;
    if (input.isKeyDown(.s)) pan.y -= 1;
    if (input.isKeyDown(.w)) pan.y += 1;

    if (pan.x != 0 or pan.y != 0) {
        self.camera_transform.translation.x += pan.x * camera_pan_speed * dt;
        self.camera_transform.translation.y += pan.y * camera_pan_speed * dt;
        self.camera.setTransform(self.camera_transform);
    }

    // Scroll is a per-frame delta, so it is read rather than accumulated here.
    const scroll = input.scrollDelta();
    if (scroll.y != 0) {
        // Scrolling up zooms in. `zoomBy` knows which way each projection's scalar has to move for
        // that; the clamp has to name the scalar, and this camera is `fixed_scale`.
        self.camera.zoomBy(1.0 + scroll.y * camera_zoom_speed);
        self.camera.projection = .{ .fixed_scale = std.math.clamp(
            self.camera.projection.fixed_scale,
            min_pixels_per_unit,
            max_pixels_per_unit,
        ) };
    }
}

pub fn onEvent(self: *Application, evt: Event) !bool {
    switch (evt) {
        .window_quit => self.runtime_ctx.quit(),
        .window_resized => |resized| try self.resizeTargets(resized.size),
        // A discrete action, so it reads the event rather than the held state — otherwise it would
        // fire on every frame the key is down.
        .key => |key_event| {
            if (key_event.key == .escape and key_event.action == .press) self.runtime_ctx.quit();
        },
        .char_input, .mouse_button, .cursor_moved, .scrolled, .window_focus_changed => {},
    }
    return true;
}

/// An offscreen target is fixed-size by design, so a resize means destroy and recreate. The pass
/// validates attachment size against the surface, so a stale target would fail the frame.
fn resizeTargets(self: *Application, size: math.Size2Du) !void {
    if (size.width == 0 or size.height == 0) return;

    var graphics = self.runtime_ctx.graphics();

    const new_depth = try graphics.createOffscreenTarget(.{
        .size = size,
        .format = .{ .depth = .d32_sfloat },
    });
    errdefer graphics.destroyOffscreenTarget(new_depth);

    const surface_format = try graphics.surfaceFormat(self.surface_handle);
    const new_scene = try graphics.createOffscreenTarget(.{
        .size = size,
        .format = .{ .color = surface_format },
        .sampled = true,
    });

    graphics.destroyOffscreenTarget(self.depth_target);
    graphics.destroyOffscreenTarget(self.scene_target);

    self.depth_target = new_depth;
    self.scene_target = new_scene;
    self.scene_renderer.depth_target = new_depth;
    self.scene_renderer.output_target = .{ .offscreen = new_scene };
    self.composite_renderer.quads.items[0].texture = .{ .offscreen = new_scene };
    // The visible extent changed with the aspect ratio, so the quad that fills it has to change too.
    self.composite_renderer.quads.items[0].transform = fullscreenTransform(size).mat4();
}

pub fn onRender(self: *Application, frame: Frame) !void {
    // Order matters: the composite pass samples what the scene pass just wrote.
    try self.scene_renderer.onRender(frame, self.camera);
    try self.composite_renderer.onRender(frame, self.composite_camera);
}

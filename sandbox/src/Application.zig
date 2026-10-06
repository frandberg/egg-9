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

pub const config = engine.application.Config{
    .window_system = .{ .glfw = .{} },
    .graphics = .{ .vulkan = .{ .enable_rendering = true, .enable_presentation = true } },
};

const RuntimeContext = engine.application.RuntimeContext(config);

allocator: std.mem.Allocator,
runtime_ctx: RuntimeContext,
window_handle: WindowHandle,
surface_handle: SurfaceHandle,
/// Colour and depth, owned together. The scene is drawn here and then blitted to the surface, so
/// a resize is one call rather than two recreations plus re-pointing whatever held the handles.
///
/// Boxed because `scene_renderer` holds a pointer to it, and this struct is returned by value from
/// `onInit` — a pointer into the temporary would dangle the moment it was copied into place.
scene: *engine.SceneTarget,

camera: engine.camera.Orthographic,
/// Kept alongside the camera because `Orthographic` stores derived matrices, not the transform.
camera_transform: math.Transform2D,
scene_renderer: engine.BatchRenderer,
blit: engine.FullscreenPass,
/// Accumulated rotation of the spinning sprite, in radians.
spin: f32,
/// TEMPORARY: frames rendered, for the stress path. Counted rather than timed because the
/// timestamp API needs an `Io` the app has no handle on; the run's wall time is known externally,
/// so frames/second falls out of the count.
frame_count: u64,
/// The scene, owned here and nowhere else.
///
/// `BatchRenderer` is immediate: it keeps no scene state between frames, so this array is the single
/// source of truth and `onRender` walks it and submits. A real game's entity would carry health,
/// velocity and the rest alongside these fields — the renderer never sees any of it, because `draw`
/// takes a `Quad` copied out at submission time rather than a handle into this array.
sprites: std.ArrayList(Sprite),
/// Index into `sprites`, not a renderer handle — there is no such thing any more. Stable because
/// nothing here removes sprites; a scene that did would want a generational id of its own.
spinning_sprite: usize,
atlas_handle: engine.Asset.AtlasHandle,

/// One thing in the scene. Deliberately a flat struct in a flat array: walking it linearly once a
/// frame to submit quads is the access pattern, and it is the shape entity storage is headed for.
const Sprite = struct {
    transform: math.Transform2D,
    texture: engine.Graphics.Texture.Handle,
    source: ?math.Rectf = null,
    source_rotated: bool = false,
    tint: math.Vec4f = .{ .x = 1, .y = 1, .z = 1, .w = 1 },
};

const log = std.log.scoped(.sandbox);

/// TEMPORARY: quads emitted per frame by the stress path, on top of the real scene. 0 disables it.
///
/// They are generated in `onRender` rather than stored, which is what immediate submission makes
/// possible — the renderer keeps no scene state, so a stress path needs no storage of its own.
const stress_quads: u32 = 0;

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
    // One call, not two: an atlas owns its page image, so loading the layout uploads the pixels too.
    const atlas_handle = asset_names.test_atlas;
    try runtime_ctx.assets().loadAtlas(atlas_handle);
    errdefer runtime_ctx.assets().unload(.{ .atlas = atlas_handle });
    // The copy runs on the transfer queue, so the texture is not resident the moment `loadTexture`
    // returns. Blocking is fine here — this is startup, not a frame. A system that loads while
    // rendering should poll `texture()` and draw a placeholder instead.
    try runtime_ctx.assets().waitUntilResident(.{ .atlas = atlas_handle });
    // Resolved once here because `Sprite` holds a *resource* handle. Systems that want to stay
    // unloadable hold the asset handle instead and resolve per frame, at submission time.
    const atlas = runtime_ctx.assets().atlas(atlas_handle) orelse return error.AssetNotLoaded;

    // No colour format: the scene is linear fp16 by default, deliberately independent of whatever
    // surface format this machine's driver offers. `FullscreenPass` converts on the way out.
    const scene = try ctx.allocator.create(engine.SceneTarget);
    errdefer ctx.allocator.destroy(scene);
    scene.* = try engine.SceneTarget.init(ctx.graphics(), .{
        .size = window_spec.size,
        .depth_format = .d32_sfloat,
    });
    errdefer scene.deinit();

    // Pass 1: quads into the scene target, depth tested.
    var scene_renderer = try engine.BatchRenderer.init(ctx.allocator, ctx.graphics(), scene, .{});
    errdefer scene_renderer.deinit();

    // Pass 2: the scene copied onto the surface. No camera and no quad — see `FullscreenPass`.
    var blit = try engine.FullscreenPass.init(ctx.graphics(), .{ .surface = surface_handle });
    errdefer blit.deinit();

    var sprites: std.ArrayList(Sprite) = .empty;
    errdefer sprites.deinit(ctx.allocator);

    // Every sprite below comes from one atlas page, so the whole scene is one bound texture and
    // one draw — which is the point of an atlas. The raw `test_texture`/`test_alpha_texture` assets
    // still exist in the registry; nothing here uses them any more.
    //
    // Sized from each sprite's *untrimmed* bounds via `sprite.transform`, which also applies the trim
    // offset and the flip between image y-down and world y-up. Doing that by hand is where the flip
    // gets lost.
    const placeSprite = struct {
        fn f(
            list: *std.ArrayList(Sprite),
            allocator: std.mem.Allocator,
            atlas_ref: engine.Atlas,
            index: u32,
            x: f32,
            y: f32,
            z: f32,
            tint: math.Vec4f,
        ) !void {
            const sprite = atlas_ref.sprite(index) orelse return error.AtlasSpriteMissing;
            const bounds = math.Transform2D{
                .translation = math.Vec3f{ .x = x, .y = y, .z = z },
                .rotation = 0,
                .scale = math.Vec2f{
                    .x = @as(f32, @floatFromInt(sprite.size.width)) * atlas_world_per_pixel,
                    .y = @as(f32, @floatFromInt(sprite.size.height)) * atlas_world_per_pixel,
                },
            };
            try list.append(allocator, .{
                .transform = sprite.transform(bounds),
                .texture = atlas_ref.page,
                .source = sprite.uv,
                .source_rotated = sprite.rotated,
                .tint = tint,
            });
        }
    }.f;

    const white = math.Vec4f{ .x = 1, .y = 1, .z = 1, .w = 1 };
    const sprites_of = asset_names.test_atlas_sprites;

    // A row across the top, purely to show the page reads correctly: eight distinct shapes, all from
    // one texture.
    for ([_]u32{
        sprites_of.circle, sprites_of.square, sprites_of.triangle, sprites_of.diamond,
        sprites_of.cross,  sprites_of.ring,   sprites_of.arrow,    sprites_of.star,
    }, 0..) |sprite_index, column| {
        const x = -0.7 + @as(f32, @floatFromInt(column)) * 0.2;
        try placeSprite(&sprites, ctx.allocator, atlas, sprite_index, x, 0.75, 0.5, white);
    }

    // Two at *equal* z, overlapping on purpose. `.less` would reject the second and make it vanish
    // in the overlap; `.less_or_equal` lets it paint over, which is what back-to-front order means
    // for co-planar sprites. Submission order is the only tie-break, and the sort is stable.
    try placeSprite(&sprites, ctx.allocator, atlas, sprites_of.checker, -0.32, 0.1, 0.4, white);
    try placeSprite(&sprites, ctx.allocator, atlas, sprites_of.bars, -0.24, 0.1, 0.4, white);

    // Blending: `ring` and `target` are mostly transparent, so whatever sits behind them shows
    // through their holes. A hard-edged rectangle there instead would mean blending never reached
    // the pipeline.
    try placeSprite(&sprites, ctx.allocator, atlas, sprites_of.heart, 0.28, 0.1, 0.8, white);
    try placeSprite(&sprites, ctx.allocator, atlas, sprites_of.ring, 0.28, 0.1, 0.2, white);

    // Tinted, so the multiply against the sampled texel is visible independently of everything else.
    try placeSprite(&sprites, ctx.allocator, atlas, sprites_of.gear, -0.6, -0.45, 0.3, .{ .x = 0.3, .y = 1.0, .z = 0.3, .w = 1.0 });

    // Submitted *last* and deliberately farthest, so submission order alone would put it in front of
    // everything. With back-to-front sorting it goes behind `moon` instead. That difference is what
    // distinguishes sorted from unsorted here, since the depth test already handles opaque occlusion.
    //
    // It also spins — see `onUpdate`. Without something animated the vertex buffer receives identical
    // bytes every frame, which is what made the single-buffered write race invisible.
    try placeSprite(&sprites, ctx.allocator, atlas, sprites_of.moon, 0.45, -0.45, 0.2, white);
    const spinning_sprite = sprites.items.len;
    try placeSprite(&sprites, ctx.allocator, atlas, sprites_of.bolt, 0.45, -0.45, 0.95, white);

    return Application{
        .allocator = ctx.allocator,
        .runtime_ctx = runtime_ctx,
        .surface_handle = surface_handle,
        .scene = scene,
        .window_handle = window_handle,
        .camera = camera,
        .camera_transform = camera_transform,
        .scene_renderer = scene_renderer,
        .blit = blit,
        .spin = 0,
        .frame_count = 0,
        .sprites = sprites,
        .spinning_sprite = spinning_sprite,
        .atlas_handle = atlas_handle,
    };
}

pub fn onDeinit(self: *Application) void {
    var runtime_ctx = self.runtime_ctx;
    self.sprites.deinit(self.allocator);
    self.blit.deinit();
    self.scene_renderer.deinit();
    self.scene.deinit();
    self.allocator.destroy(self.scene);
    runtime_ctx.assets().unload(.{ .atlas = self.atlas_handle });
    runtime_ctx.present().destroySurface(self.surface_handle);
    runtime_ctx.windowSystem().destroyWindow(self.window_handle);
}

const spin_speed: f32 = 0.6;

/// World units per atlas pixel. The page's sprites are 48px, so at 1/300 each draws 0.16 world units
/// — about 48 screen pixels at the camera's starting 300 px/unit, and small enough that eight fit
/// across the view with gaps.
const atlas_world_per_pixel: f32 = 1.0 / 300.0;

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

    // Rewriting a sprite's transform every frame is what exercises the dynamic vertex buffer's
    // per-frame slots: the bytes actually differ from frame to frame, so a write landing in a slot
    // an earlier frame still reads would show up as a torn or stuttering quad rather than nothing.
    //
    // Written straight into the app's own array. There is no renderer-side copy to keep in step —
    // `onRender` reads whatever is here at the moment it submits.
    self.spin = @mod(self.spin + spin_speed * dt, std.math.tau);
    // Only the rotation: translation and scale came from `sprite.transform`, which sized the quad
    // from the sprite's untrimmed bounds. Rebuilding the whole transform here would discard that.
    self.sprites.items[self.spinning_sprite].transform.rotation = self.spin;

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

/// The scene is one call: `SceneTarget` recreates colour and depth together and keeps their formats,
/// so neither the renderer drawing into it nor the pass sampling it needs re-pointing.
///
/// The surface needs telling too, and this is the app's job because the app is what created it. On
/// macOS, Windows and X11 it is very nearly a no-op — the swapchain rebuilds itself from
/// `VkSurfaceCapabilitiesKHR.currentExtent`, which is authoritative there, and this only marks it
/// dirty a frame earlier than the driver's own `OutOfDateKHR` would. On Wayland `currentExtent` is
/// `0xFFFFFFFF` and the swapchain has nothing to go on but the size it was last given, so without
/// this it rebuilds itself at the old size forever.
fn resizeTargets(self: *Application, size: math.Size2Du) !void {
    try self.runtime_ctx.graphics().resizeSurface(self.surface_handle, size);
    try self.scene.resize(size);
}

pub fn onRender(self: *Application, frame: Frame) !void {
    // The whole scene, re-recorded. The order these are handed to `draw` is not the order they are
    // drawn in — `render` sorts by depth and culls against the camera — so this loop is free to walk
    // the array however it likes.
    for (self.sprites.items) |sprite| {
        try self.scene_renderer.draw(.{
            .transform = sprite.transform,
            .texture = sprite.texture,
            .source = sprite.source,
            .source_rotated = sprite.source_rotated,
            .tint = sprite.tint,
        });
    }

    if (stress_quads > 0) try self.drawStressQuads();

    // Order matters: the composite pass samples what the scene pass just wrote.
    try self.scene_renderer.render(frame, self.camera);
    try self.blit.render(frame, self.scene);

    if (stress_quads > 0) self.reportFrameTime();
}

/// TEMPORARY: a grid of `stress_quads` quads filling the view, to measure the batch renderer.
///
/// Sized and placed to stay *inside* the camera's world bounds so none of them are culled — the
/// point is to push the sort, the vertex write and the draw, not to measure culling.
fn drawStressQuads(self: *Application) !void {
    const side: u32 = std.math.sqrt(stress_quads);
    const extent: f32 = 2.0;
    const step: f32 = extent / @as(f32, @floatFromInt(side));

    const atlas = self.runtime_ctx.assets().atlas(self.atlas_handle) orelse return;
    const sprite = atlas.sprite(asset_names.test_atlas_sprites.square) orelse return;

    for (0..stress_quads) |i| {
        const col: f32 = @floatFromInt(i % side);
        const row: f32 = @floatFromInt(i / side);

        try self.scene_renderer.draw(.{
            .transform = .{
                .translation = .{
                    .x = -extent * 0.5 + col * step,
                    .y = -extent * 0.5 + row * step,
                    // Spread across depth so the sort has real work rather than one tied run.
                    .z = @as(f32, @floatFromInt(i % 97)) / 97.0,
                },
                .rotation = 0,
                .scale = .{ .x = step, .y = step },
            },
            .texture = atlas.page,
            .source = sprite.uv,
        });
    }
}

fn reportFrameTime(self: *Application) void {
    self.frame_count += 1;
    if (self.frame_count % 60 != 0) return;
    log.info("stress: {} quads, {} frames rendered", .{ stress_quads, self.frame_count });
}

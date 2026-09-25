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
texture_handle: engine.Asset.TextureHandle,
alpha_texture_handle: engine.Asset.TextureHandle,
atlas_handle: engine.Asset.AtlasHandle,

/// One thing in the scene. Deliberately a flat struct in a flat array: walking it linearly once a
/// frame to submit quads is the access pattern, and it is the shape entity storage is headed for.
const Sprite = struct {
    transform: math.Transform2D,
    texture: engine.Graphics.ShaderData.TextureSource,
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
    const texture_handle = asset_names.test_texture;
    try runtime_ctx.assets().loadTexture(texture_handle);
    errdefer runtime_ctx.assets().unload(.{ .texture = texture_handle });

    const alpha_texture_handle = asset_names.test_alpha_texture;
    try runtime_ctx.assets().loadTexture(alpha_texture_handle);
    errdefer runtime_ctx.assets().unload(.{ .texture = alpha_texture_handle });

    // One call, not two: an atlas owns its page image, so loading the layout uploads the pixels too.
    const atlas_handle = asset_names.test_atlas;
    try runtime_ctx.assets().loadAtlas(atlas_handle);
    errdefer runtime_ctx.assets().unload(.{ .atlas = atlas_handle });
    // The copy runs on the transfer queue, so the texture is not resident the moment `loadTexture`
    // returns. Blocking is fine here — this is startup, not a frame. A system that loads while
    // rendering should poll `texture()` and draw a placeholder instead.
    try runtime_ctx.assets().waitUntilResident(.{ .texture = texture_handle });
    try runtime_ctx.assets().waitUntilResident(.{ .texture = alpha_texture_handle });
    try runtime_ctx.assets().waitUntilResident(.{ .atlas = atlas_handle });
    // Resolved once here because `Sprite` holds a *resource* handle. Systems that want to stay
    // unloadable hold the asset handle instead and resolve per frame, at submission time.
    const texture = runtime_ctx.assets().texture(texture_handle) orelse return error.AssetNotLoaded;
    const alpha_texture = runtime_ctx.assets().texture(alpha_texture_handle) orelse return error.AssetNotLoaded;
    const atlas = runtime_ctx.assets().atlas(atlas_handle) orelse return error.AssetNotLoaded;

    // Colour matches the surface so the blit is a straight copy rather than a format conversion.
    const surface_format = try runtime_ctx.graphics().surfaceFormat(surface_handle);
    const scene = try ctx.allocator.create(engine.SceneTarget);
    errdefer ctx.allocator.destroy(scene);
    scene.* = try engine.SceneTarget.init(ctx.graphics(), .{
        .size = window_spec.size,
        .color_format = surface_format,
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

    // Three sprites, submitted back to front. Blending needs that order: a transparent fragment
    // still writes depth, so a nearer transparent quad drawn *first* would reject whatever is behind
    // it and composite against the clear colour instead. The third is what still proves the depth
    // test, since with back-to-front order alone a later draw would win regardless.

    // 1. Farther (z=0.5), opaque, up and to the right. Submitted first so the transparent quad has
    //    something behind it to show through to.
    try sprites.append(ctx.allocator, .{
        .transform = .{
            .translation = math.Vec3f{ .x = 0.4, .y = 0.4, .z = 0.5 },
            .rotation = 0,
            .scale = math.Vec2f{ .x = 1.0, .y = 1.0 },
        },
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
    try sprites.append(ctx.allocator, .{
        .transform = .{
            .translation = math.Vec3f{ .x = 0, .y = 0, .z = 0.0 },
            .rotation = 0,
            .scale = math.Vec2f{ .x = 1.0, .y = 1.0 },
        },
        .texture = .{ .texture = alpha_texture },
    });

    // 3. Farthest (z=0.9), submitted *last* and deliberately out of order: submission order alone
    //    would put it in front of both. It sits behind the alpha quad's transparent right half, so
    //    with back-to-front sorting it shows *through* that half — and without sorting it is drawn
    //    last, fails the depth test there, and that region shows the clear colour instead. That
    //    difference is the only thing in this scene that distinguishes sorted from unsorted, since
    //    the depth test already produces correct occlusion for everything opaque.
    //
    //    It also spins — see `onUpdate`. Without something animated the vertex buffer receives
    //    identical bytes every frame, which is what made the single-buffered write race invisible.
    const spinning_sprite = sprites.items.len;
    try sprites.append(ctx.allocator, .{
        .transform = spinningQuadTransform(0),
        .texture = .{ .texture = texture },
        // Tinted green, and the whole texture rather than a sub-rect: the two features are visible
        // independently rather than one masking the other.
        .tint = .{ .x = 0.3, .y = 1.0, .z = 0.3, .w = 1.0 },
    });

    // Four atlas sprites, one page, one bound texture — which is the whole point of an atlas. Without
    // one these would be four textures, and seventeen such sprites would not fit in a batch at all.
    //
    // Sized from each sprite's *untrimmed* bounds, so `plain` and `trimmed` occupy identical
    // on-screen rectangles even though the second stores far fewer pixels. That equality is the
    // trim test: the trimmed sprite's content must sit offset inside those bounds, not stretched to
    // fill them.
    // Positions are explicit rather than evenly stepped so the first two *overlap* on purpose. They
    // sit at equal z, where the `.less` depth compare would reject the second and make it vanish in
    // the overlap; `.less_or_equal` lets it paint over, which is what back-to-front order means for
    // co-planar sprites. The last two are spaced clear so their own features stay readable.
    for ([_]struct { sprite: u32, x: f32 }{
        .{ .sprite = asset_names.test_atlas_sprites.plain, .x = -0.6 },
        .{ .sprite = asset_names.test_atlas_sprites.trimmed, .x = -0.5 },
        .{ .sprite = asset_names.test_atlas_sprites.rotated, .x = 0.1 },
        .{ .sprite = asset_names.test_atlas_sprites.rotated_trimmed, .x = 0.6 },
    }) |placement| {
        const sprite = atlas.sprite(placement.sprite) orelse return error.AtlasSpriteMissing;

        const bounds = math.Transform2D{
            .translation = math.Vec3f{ .x = placement.x, .y = 0.75, .z = 0.05 },
            .rotation = 0,
            .scale = math.Vec2f{
                .x = @as(f32, @floatFromInt(sprite.size.width)) * atlas_world_per_pixel,
                .y = @as(f32, @floatFromInt(sprite.size.height)) * atlas_world_per_pixel,
            },
        };

        try sprites.append(ctx.allocator, .{
            // `transform` applies the trim offset, including the flip between image y-down and
            // world y-up. Doing it by hand is where that flip gets lost.
            .transform = sprite.transform(bounds),
            .texture = .{ .texture = atlas.page },
            .source = sprite.uv,
            .source_rotated = sprite.rotated,
        });
    }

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
        .texture_handle = texture_handle,
        .alpha_texture_handle = alpha_texture_handle,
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
    runtime_ctx.assets().unload(.{ .texture = self.alpha_texture_handle });
    runtime_ctx.assets().unload(.{ .texture = self.texture_handle });
    runtime_ctx.present().destroySurface(self.surface_handle);
    runtime_ctx.windowSystem().destroyWindow(self.window_handle);
}

const spin_speed: f32 = 0.6;

fn spinningQuadTransform(rotation: f32) math.Transform2D {
    return .{
        // Positioned to sit behind the alpha quad's transparent right half — see where it is added.
        .translation = math.Vec3f{ .x = 0.3, .y = -0.3, .z = 0.9 },
        .rotation = rotation,
        .scale = math.Vec2f{ .x = 1.0, .y = 1.0 },
    };
}

/// World units per atlas pixel. At the camera's starting 300 px/unit a 30px sprite draws 90px wide,
/// which is large enough to read the orientation marker on.
const atlas_world_per_pixel: f32 = 1.0 / 100.0;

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
    self.sprites.items[self.spinning_sprite].transform = spinningQuadTransform(self.spin);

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

/// One call: `SceneTarget` recreates colour and depth together and keeps their formats, so neither
/// the renderer drawing into it nor the pass sampling it needs re-pointing.
fn resizeTargets(self: *Application, size: math.Size2Du) !void {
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

    const texture = self.runtime_ctx.assets().texture(self.texture_handle) orelse return;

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
            .texture = .{ .texture = texture },
        });
    }
}

fn reportFrameTime(self: *Application) void {
    self.frame_count += 1;
    if (self.frame_count % 60 != 0) return;
    log.info("stress: {} quads, {} frames rendered", .{ stress_quads, self.frame_count });
}

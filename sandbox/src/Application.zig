const std = @import("std");
const engine = @import("egg-9");
const math = engine.math;
const asset_names = @import("asset_names");

const Event = engine.WindowSystem.Event;

const WindowHandle = engine.WindowSystem.WindowHandle;
const SurfaceHandle = engine.Gpu.SurfaceHandle;
const Frame = engine.Frame;

const Application = @This();

pub const config = engine.application.Config{
    .window_system = .{ .glfw = .{} },
    .gpu = .{ .vulkan = .{ .enable_rendering = true, .enable_presentation = true } },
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
scene_renderer: engine.BatchRenderer,
blit: engine.FullscreenPass,
/// TEMPORARY: frames rendered, for the stress path. Counted rather than timed because the
/// timestamp API needs an `Io` the app has no handle on; the run's wall time is known externally,
/// so frames/second falls out of the count.
frame_count: u64,
/// The live world: one `Sprite` per entity in `demo.json`, built from the authored scene in `onInit`.
///
/// `BatchRenderer` is immediate: it keeps no scene state between frames, so this store is the single
/// source of truth and `onRender` walks it and submits. A real game's live entity would carry health,
/// velocity and the rest alongside these fields — the renderer never sees any of it, because `draw`
/// takes a `Quad` copied out at submission time rather than a handle into the store.
world: engine.EntityStore(Sprite),
/// Every atlas loaded, so `onDeinit` unloads exactly what `onInit` loaded: the ones the scene names,
/// plus `atlas_handle`.
atlases: std.ArrayList(engine.asset.AtlasHandle),
/// The stress path draws from this atlas whether or not the scene does.
atlas_handle: engine.asset.AtlasHandle,

/// An **authored** sprite: what `assets/scenes/demo.json` holds, and all a level editor would edit.
/// Plain data, loaded by `engine.scene` reflectively — nothing here is written by hand to read it.
///
/// The sprite is named, not indexed: `"bolt"` survives the atlas being re-exported in another order,
/// where a stored index would silently draw a different shape. What each sprite in the scene is *for*
/// is recorded in `sandbox/CLAUDE.md`, since JSON has nowhere to say it.
const SceneSprite = struct {
    /// `z` is depth: farther is larger, and `BatchRenderer` draws farthest first.
    position: math.Vec3f,
    atlas: engine.asset.AtlasHandle,
    sprite: engine.BoundedString(32),
    tint: math.Vec4f = .{ .x = 1, .y = 1, .z = 1, .w = 1 },
    /// Radians per second.
    spin_speed: f32 = 0,
};

/// A **live** sprite: what the frame works on, built from a `SceneSprite` in `spawnScene`. Holds a
/// resolved texture and texture coordinates rather than names — the engine never sees this type.
const Sprite = struct {
    transform: math.Transform2D,
    texture: engine.Gpu.Texture.Handle,
    source: ?math.Rectf = null,
    source_rotated: bool = false,
    tint: math.Vec4f = .{ .x = 1, .y = 1, .z = 1, .w = 1 },
    spin_speed: f32 = 0,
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

    // `fixed_scale`, so resizing the window reveals more or less of the scene and never changes how
    // large a quad appears. `near`/`far` and the identity transform are the defaults.
    const camera = engine.camera.Orthographic.init(.{
        .projection = .{ .fixed_scale = default_pixels_per_unit },
    });

    var atlases: std.ArrayList(engine.asset.AtlasHandle) = .empty;
    errdefer {
        for (atlases.items) |handle| runtime_ctx.assets().unload(.{ .atlas = handle });
        atlases.deinit(ctx.allocator);
    }
    // The stress path's atlas, loaded whether or not the scene names it. The name comes from
    // `asset_names`, generated from registry.json, so renaming or removing the asset breaks the build
    // instead of failing at run time.
    const atlas_handle = asset_names.test_atlas;
    try loadAtlasOnce(&runtime_ctx, ctx.allocator, &atlases, atlas_handle);

    // No colour format: the scene is linear fp16 by default, deliberately independent of whatever
    // surface format this machine's driver offers. `FullscreenPass` converts on the way out.
    const scene = try ctx.allocator.create(engine.SceneTarget);
    errdefer ctx.allocator.destroy(scene);
    scene.* = try engine.SceneTarget.init(ctx.gpu(), .{
        .size = window_spec.size,
        .depth_format = .d32_sfloat,
    });
    errdefer scene.deinit();

    // Pass 1: quads into the scene target, depth tested.
    var scene_renderer = try engine.BatchRenderer.init(ctx.allocator, ctx.gpu(), scene, .{});
    errdefer scene_renderer.deinit();

    // Pass 2: the scene copied onto the surface. No camera and no quad — see `FullscreenPass`.
    var blit = try engine.FullscreenPass.init(ctx.gpu(), .{ .surface = surface_handle });
    errdefer blit.deinit();

    var world: engine.EntityStore(Sprite) = .init(ctx.allocator);
    errdefer world.deinit();
    try spawnScene(&runtime_ctx, ctx.allocator, &atlases, &world);

    return Application{
        .allocator = ctx.allocator,
        .runtime_ctx = runtime_ctx,
        .surface_handle = surface_handle,
        .scene = scene,
        .window_handle = window_handle,
        .camera = camera,
        .scene_renderer = scene_renderer,
        .blit = blit,
        .frame_count = 0,
        .world = world,
        .atlases = atlases,
        .atlas_handle = atlas_handle,
    };
}

/// Load an atlas if this app has not already, wait for its page to be resident, and record it so
/// `onDeinit` unloads it. One call per atlas, not two: an atlas owns its page image, so `loadAtlas`
/// reads the layout, decodes the PNG and uploads the pixels together. Blocking is fine here — this is startup, not a frame; a system that loads
/// while rendering would poll `atlas()` and draw a placeholder instead.
fn loadAtlasOnce(
    runtime_ctx: *RuntimeContext,
    allocator: std.mem.Allocator,
    atlases: *std.ArrayList(engine.asset.AtlasHandle),
    handle: engine.asset.AtlasHandle,
) !void {
    for (atlases.items) |loaded| if (loaded.eql(handle)) return;
    // Recorded before loading, so an `onInit` that fails afterwards unloads it; unloading something
    // that never finished loading is a no-op.
    try atlases.append(allocator, handle);
    try runtime_ctx.assets().loadAtlas(handle);
    try runtime_ctx.assets().waitUntilResident(.{ .atlas = handle });
}

/// Build the live world from `demo.json`. Game code, not an engine call: what an authored entity
/// becomes is this app's decision, and the runtime plays no part in it.
///
/// **One pass, because no sprite refers to another.** The day one does — a door naming its key — the
/// world needs every live handle before any entity is built, so references can point forward in the
/// file; see the two-pass recipe in `src/engine/scene/scene_test.zig`.
fn spawnScene(
    runtime_ctx: *RuntimeContext,
    allocator: std.mem.Allocator,
    atlases: *std.ArrayList(engine.asset.AtlasHandle),
    world: *engine.EntityStore(Sprite),
) !void {
    const assets = runtime_ctx.assets();
    try assets.loadScene(asset_names.demo);
    // `parse` copies everything it needs, so the file's bytes can go as soon as it returns.
    defer assets.unload(.{ .scene = asset_names.demo });

    var diagnostics: engine.scene.Diagnostics = .{};
    var level = engine.scene.Scene(SceneSprite).parse(allocator, assets.sceneBytes(asset_names.demo).?, &diagnostics) catch |err| {
        if (diagnostics.entity) |entity| {
            log.err("demo scene: {t} at '{s}' in entity {f}", .{ err, diagnostics.path, entity });
        } else {
            log.err("demo scene: {t}", .{err});
        }
        return err;
    };
    defer level.deinit();

    for (level.uuids(), level.entities()) |uuid, authored| {
        try loadAtlasOnce(runtime_ctx, allocator, atlases, authored.atlas);
        // Resolved once, here, because a live `Sprite` holds the page's *resource* handle. A system
        // that wanted to stay unloadable would hold the asset handle instead and resolve per frame.
        const atlas = assets.atlas(authored.atlas) orelse return error.AssetNotLoaded;
        const index = atlas.layout.find(authored.sprite.text()) orelse {
            log.err("demo scene: entity {f} names sprite '{s}', which its atlas does not have", .{ uuid, authored.sprite.text() });
            return error.UnknownAtlasSprite;
        };
        const sprite = atlas.sprite(index) orelse return error.UnknownAtlasSprite;

        // Sized from the sprite's *untrimmed* bounds via `sprite.transform`, which also applies the
        // trim offset and the flip between image y-down and world y-up. Doing that by hand is where
        // the flip gets lost.
        const bounds = math.Transform2D{
            .translation = authored.position,
            .rotation = 0,
            .scale = .{
                .x = @as(f32, @floatFromInt(sprite.size.width)) * atlas_world_per_pixel,
                .y = @as(f32, @floatFromInt(sprite.size.height)) * atlas_world_per_pixel,
            },
        };
        _ = try world.create(.{
            .transform = sprite.transform(bounds),
            .texture = atlas.page,
            .source = sprite.uv,
            .source_rotated = sprite.rotated,
            .tint = authored.tint,
            .spin_speed = authored.spin_speed,
        });
    }
}

pub fn onDeinit(self: *Application) void {
    var runtime_ctx = self.runtime_ctx;
    self.world.deinit();
    self.blit.deinit();
    self.scene_renderer.deinit();
    self.scene.deinit();
    self.allocator.destroy(self.scene);
    for (self.atlases.items) |handle| runtime_ctx.assets().unload(.{ .atlas = handle });
    self.atlases.deinit(self.allocator);
    runtime_ctx.present().destroySurface(self.surface_handle);
    runtime_ctx.windowSystem().destroyWindow(self.window_handle);
}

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
        var panned = self.camera.transform();
        panned.translation.x += pan.x * camera_pan_speed * dt;
        panned.translation.y += pan.y * camera_pan_speed * dt;
        self.camera.setTransform(panned);
    }

    // Rewriting a sprite's transform every frame is what exercises the dynamic vertex buffer's
    // per-frame slots: the bytes actually differ from frame to frame, so a write landing in a slot
    // an earlier frame still reads would show up as a torn or stuttering quad rather than nothing.
    //
    // Written straight into the live world. There is no renderer-side copy to keep in step —
    // `onRender` reads whatever is here at the moment it submits.
    var it = self.world.iterator();
    while (it.next()) |entry| {
        const sprite = entry.entity;
        if (sprite.spin_speed == 0) continue;
        // Only the rotation: translation and scale came from the atlas sprite's untrimmed bounds,
        // and rebuilding the whole transform here would discard that.
        sprite.transform.rotation = @mod(sprite.transform.rotation + sprite.spin_speed * dt, std.math.tau);
    }

    // Scroll is a per-frame delta, so it is read rather than accumulated here.
    const scroll = input.scrollDelta();
    if (scroll.y != 0) {
        // Scrolling up zooms in. `zoomBy` knows which way each projection's scalar has to move for
        // that, and `clampZoom` holds it in range without this having to name the variant.
        self.camera.zoomBy(1.0 + scroll.y * camera_zoom_speed);
        self.camera.clampZoom(min_pixels_per_unit, max_pixels_per_unit);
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
    try self.runtime_ctx.gpu().resizeSurface(self.surface_handle, size);
    try self.scene.resize(size);
}

pub fn onRender(self: *Application, frame: Frame) !void {
    // The whole scene, re-recorded. The order these are handed to `draw` is not the order they are
    // drawn in — `render` sorts by depth and culls against the camera — so this loop is free to walk
    // the store however it likes.
    var it = self.world.constIterator();
    while (it.next()) |entry| {
        const sprite = entry.entity.*;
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

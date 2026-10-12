const std = @import("std");
const engine = @import("egg-9");
const math = engine.math;
const asset_names = @import("asset_names");

const Application = @This();

pub const config = engine.application.Config{
    .window_system = .{ .glfw = .{} },
    .gpu = .{ .vulkan = .{ .enable_rendering = true, .enable_presentation = true } },
};

const RuntimeContext = engine.application.RuntimeContext(config);

runtime_ctx: RuntimeContext,
view: *engine.WindowView,
camera: engine.camera.Orthographic,
camera_control: engine.camera.PanZoom,
/// Every atlas the scene names, loaded once each and unloaded together in `onDeinit`.
atlases: engine.AtlasSet(config),
/// The live world: one `Sprite` per entity in `demo.json`, built in `onInit`. `BatchRenderer` keeps
/// nothing between frames, so this is the single source of truth and `onRender` walks it.
world: engine.EntityStore(Sprite),

/// An **authored** sprite: what `assets/scenes/demo.json` holds, and all a level editor edits. What
/// each entity in the file is *for* is recorded in `sandbox/CLAUDE.md`, since JSON cannot say it.
const SceneSprite = struct {
    /// `z` is depth: farther is larger, and `BatchRenderer` draws farthest first.
    position: math.Vec3f,
    sprite: engine.SpriteRef,
    tint: math.Vec4f = .{ .x = 1, .y = 1, .z = 1, .w = 1 },
    /// Radians per second.
    spin_speed: f32 = 0,
};

/// A **live** sprite: what the frame works on. The engine never sees this type — `onRender` hands the
/// renderer a copy of `quad`.
const Sprite = struct {
    quad: engine.BatchRenderer.Quad,
    spin_speed: f32,
};

/// World units per atlas pixel: a 48px sprite is 0.16 units, about 48 screen pixels at the starting
/// zoom, and eight fit across the view with gaps.
const world_per_pixel: f32 = 1.0 / 300.0;

pub fn onInit(ctx: *RuntimeContext) !Application {
    const view = try engine.WindowView.create(config, ctx, .{
        .window = .{ .size = .{ .width = 600, .height = 600 }, .title = "sandbox" },
    });
    errdefer view.destroy();

    var atlases: engine.AtlasSet(config) = .init(ctx.allocator, ctx.assets());
    errdefer atlases.deinit();

    var world: engine.EntityStore(Sprite) = .init(ctx.allocator);
    errdefer world.deinit();

    // Building the live world is game code: what an authored entity becomes is this app's decision.
    // One pass, because no sprite refers to another — the two-pass recipe in
    // `src/engine/scene/scene_test.zig` is what to copy the day one does.
    var level = try engine.scene.Scene(SceneSprite).loadAsset(config, ctx.allocator, ctx.assets(), asset_names.demo);
    defer level.deinit();
    for (level.entities()) |authored| {
        _ = try world.create(.{
            .quad = try atlases.resolve(authored.sprite, .{
                .position = authored.position,
                .world_per_pixel = world_per_pixel,
                .tint = authored.tint,
            }),
            .spin_speed = authored.spin_speed,
        });
    }

    return .{
        .runtime_ctx = ctx.*,
        .view = view,
        // `fixed_scale`, so resizing the window reveals more or less of the scene rather than
        // rescaling it.
        .camera = .init(.{ .projection = .{ .fixed_scale = 300 } }),
        .camera_control = .{ .zoom_range = .{ 30, 2400 } },
        .atlases = atlases,
        .world = world,
    };
}

pub fn onDeinit(self: *Application) void {
    self.world.deinit();
    self.atlases.deinit();
    self.view.destroy();
}

pub fn onUpdate(self: *Application, time_step: std.Io.Duration) !void {
    const dt = engine.time.seconds(time_step);
    self.camera_control.update(&self.camera, self.runtime_ctx.input(), dt);

    var it = self.world.iterator();
    while (it.next()) |entry| {
        const sprite = entry.entity;
        if (sprite.spin_speed == 0) continue;
        // Only the rotation: translation and scale came from the atlas sprite's untrimmed bounds.
        // The bytes reaching the GPU differ every frame because of this, which is what keeps a
        // per-frame-slot write race visible rather than masked by identical data.
        sprite.quad.transform.rotation = @mod(sprite.quad.transform.rotation + sprite.spin_speed * dt, std.math.tau);
    }
}

pub fn onEvent(self: *Application, event: engine.WindowSystem.Event) !bool {
    try self.view.handleEvent(event);
    switch (event) {
        .window_quit => self.runtime_ctx.quit(),
        // A discrete action, so it reads the event rather than the held state.
        .key => |key| if (key.key == .escape and key.action == .press) self.runtime_ctx.quit(),
        else => {},
    }
    return true;
}

pub fn onRender(self: *Application, frame: engine.Frame) !void {
    // The order quads are handed over in is not the order they are drawn in — `render` sorts by depth
    // and culls against the camera — so this walks the store however it likes.
    var it = self.world.constIterator();
    while (it.next()) |entry| try self.view.draw(entry.entity.quad);
    try self.view.present(frame, self.camera);
}

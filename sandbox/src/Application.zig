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
/// One body per sprite that has a collider. Its own store, written from `world` every update — see
/// `engine.physics.World` for why physics does not read the entity store directly.
physics: engine.physics.World(engine.EntityHandle),
/// The sprite the arrow keys move, if the scene marks one as the player.
player: ?engine.EntityHandle,
/// This frame's contact normals, drawn as bars so the direction is visible. Rebuilt every update.
contact_markers: std.ArrayList(engine.BatchRenderer.Quad),
/// The atlas sprite the markers are drawn with, stretched.
marker: engine.BatchRenderer.Quad,

/// An **authored** sprite: what `assets/scenes/demo.json` holds, and all a level editor edits. What
/// each entity in the file is *for* is recorded in `sandbox/CLAUDE.md`, since JSON cannot say it.
const SceneSprite = struct {
    /// `z` is depth: farther is larger, and `BatchRenderer` draws farthest first.
    position: math.Vec3f,
    sprite: engine.SpriteRef,
    tint: math.Vec4f = .{ .x = 1, .y = 1, .z = 1, .w = 1 },
    /// Radians per second.
    spin_speed: f32 = 0,
    /// Shape for collision detection, or `null` for decoration. Exercises a `union(enum)` inside an
    /// optional in a scene file, as well as physics.
    collider: ?engine.physics.Collider = null,
    /// Moved by the arrow keys. At most one in a scene; a second is ignored.
    player: bool = false,
};

/// A **live** sprite: what the frame works on. The engine never sees this type — `onRender` hands the
/// renderer a copy of `quad`.
const Sprite = struct {
    quad: engine.BatchRenderer.Quad,
    /// The authored tint, restored every frame before contacts recolour the sprite.
    tint: math.Vec4f,
    spin_speed: f32,
    body: ?engine.physics.BodyHandle,
};

/// What a sprite in contact is tinted.
const contact_tint = math.Vec4f{ .x = 1, .y = 0.3, .z = 0.3, .w = 1 };
/// World units per second.
const player_speed: f32 = 0.6;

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

    var physics: engine.physics.World(engine.EntityHandle) = .init(ctx.allocator);
    errdefer physics.deinit();
    var player: ?engine.EntityHandle = null;

    // Building the live world is game code: what an authored entity becomes is this app's decision.
    // One pass, because no sprite refers to another — the two-pass recipe in
    // `src/engine/scene/scene_test.zig` is what to copy the day one does.
    var level = try engine.scene.Scene(SceneSprite).loadAsset(config, ctx.allocator, ctx.assets(), asset_names.demo);
    defer level.deinit();
    for (level.entities()) |authored| {
        const quad = try atlases.resolve(authored.sprite, .{
            .position = authored.position,
            .world_per_pixel = world_per_pixel,
            .tint = authored.tint,
        });
        const handle = try world.create(.{ .quad = quad, .tint = authored.tint, .spin_speed = authored.spin_speed, .body = null });
        if (authored.collider) |collider| {
            world.get(handle).?.body = try physics.add(.{
                .collider = collider,
                .position = .{ .x = quad.transform.translation.x, .y = quad.transform.translation.y },
                .user = handle,
            });
        }
        if (authored.player and player == null) player = handle;
    }

    const marker = try atlases.resolve(.{ .atlas = asset_names.test_atlas, .name = try .fromText("square") }, .{
        .position = .{ .x = 0, .y = 0, .z = 0 },
        .world_per_pixel = world_per_pixel,
    });

    return .{
        .runtime_ctx = ctx.*,
        .view = view,
        // `fixed_scale`, so resizing the window reveals more or less of the scene rather than
        // rescaling it.
        .camera = .init(.{ .projection = .{ .fixed_scale = 300 } }),
        .camera_control = .{ .zoom_range = .{ 30, 2400 } },
        .atlases = atlases,
        .world = world,
        .physics = physics,
        .player = player,
        .contact_markers = .empty,
        .marker = marker,
    };
}

pub fn onDeinit(self: *Application) void {
    self.contact_markers.deinit(self.runtime_ctx.allocator);
    self.physics.deinit();
    self.world.deinit();
    self.atlases.deinit();
    self.view.destroy();
}

pub fn onUpdate(self: *Application, time_step: std.Io.Duration) !void {
    const dt = engine.time.seconds(time_step);
    const input = self.runtime_ctx.input();
    self.camera_control.update(&self.camera, input, dt);

    if (self.player) |player| if (self.world.get(player)) |sprite| {
        var direction = math.Vec2f{ .x = 0, .y = 0 };
        if (input.isKeyDown(.left)) direction.x -= 1;
        if (input.isKeyDown(.right)) direction.x += 1;
        if (input.isKeyDown(.down)) direction.y -= 1;
        if (input.isKeyDown(.up)) direction.y += 1;
        sprite.quad.transform.translation.x += direction.x * player_speed * dt;
        sprite.quad.transform.translation.y += direction.y * player_speed * dt;
    };

    var it = self.world.iterator();
    while (it.next()) |entry| {
        const sprite = entry.entity;
        if (sprite.spin_speed == 0) continue;
        // Only the rotation: translation and scale came from the atlas sprite's untrimmed bounds.
        // The bytes reaching the GPU differ every frame because of this, which is what keeps a
        // per-frame-slot write race visible rather than masked by identical data.
        sprite.quad.transform.rotation = @mod(sprite.quad.transform.rotation + sprite.spin_speed * dt, std.math.tau);
    }

    try self.detectContacts();
}

/// Write every sprite's transform into its body, ask the physics world what overlaps, and show it:
/// both sprites in a contact turn red, and a bar from the second body points along the normal.
///
/// The spinning bolt has a box collider, so its contacts exercise a rotating box against the player's
/// circle as it turns.
fn detectContacts(self: *Application) !void {
    var it = self.world.iterator();
    while (it.next()) |entry| {
        const sprite = entry.entity;
        sprite.quad.tint = sprite.tint;
        if (sprite.body) |body| self.physics.setTransform(body, sprite.quad.transform);
    }

    self.contact_markers.clearRetainingCapacity();
    for (try self.physics.findContacts()) |contact| {
        for (contact.users) |user| if (self.world.get(user)) |sprite| {
            sprite.quad.tint = contact_tint;
        };
        const b = self.physics.get(contact.b).?;
        var bar = self.marker;
        bar.transform = .{
            .translation = .{ .x = b.position.x + contact.normal.x * 0.06, .y = b.position.y + contact.normal.y * 0.06, .z = 0.01 },
            .rotation = std.math.atan2(contact.normal.y, contact.normal.x),
            .scale = .{ .x = 0.12, .y = 0.008 },
        };
        try self.contact_markers.append(self.runtime_ctx.allocator, bar);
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
    for (self.contact_markers.items) |bar| try self.view.draw(bar);
    try self.view.present(frame, self.camera);
}

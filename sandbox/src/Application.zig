const std = @import("std");
const engine = @import("egg-9");
const math = engine.math;
const asset_names = @import("asset_names");
const scene_types = @import("scene_types.zig");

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
/// The live world: one `Sprite` per entity in `level.json`, built in `onInit`. `BatchRenderer` keeps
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

/// The **authored** sprite, in its own file so the editor can read it too.
const SceneSprite = scene_types.Entity;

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
/// World units (tiles) per second.
const player_speed: f32 = 4;

/// What shows above the sky layer: its own top colour (sRGB 74, 128, 214), in the scene's linear
/// space, so the sky has no edge to find.
const sky_colour = engine.rendering.RenderPass.ColorClearValue{ .float = .{ 0.0685, 0.2159, 0.6724, 1 } };

/// The background, back to front. The sky barely moves and stops at the horizon; the hills are bands
/// scrolling at a quarter and half the camera's speed — the parallax under WASD is the check. Tile
/// sizes keep the art at the sprites' density, 16 px to a world unit.
const backgrounds = [_]struct { texture: engine.asset.TextureHandle, layer: engine.BackgroundPass.Layer }{
    .{ .texture = asset_names.bg_sky, .layer = .{
        .texture = undefined,
        .tile_size = .{ .x = 1, .y = 8 },
        .parallax = .{ .x = 0.05, .y = 0.05 },
        .offset = .{ .x = 0, .y = -3 },
        .repeat_y = false,
    } },
    .{ .texture = asset_names.bg_hills_far, .layer = .{
        .texture = undefined,
        .tile_size = .{ .x = 8, .y = 3 },
        .parallax = .{ .x = 0.25, .y = 0.25 },
        .offset = .{ .x = 0, .y = -3 },
        .repeat_y = false,
    } },
    .{ .texture = asset_names.bg_hills_near, .layer = .{
        .texture = undefined,
        .tile_size = .{ .x = 8, .y = 3 },
        .parallax = .{ .x = 0.5, .y = 0.5 },
        .offset = .{ .x = 0, .y = -4.5 },
        .repeat_y = false,
    } },
};

pub fn onInit(ctx: *RuntimeContext) !Application {
    const view = try engine.WindowView.create(config, ctx, .{
        .window = .{ .size = .{ .width = 960, .height = 540 }, .title = "sandbox" },
        // Pixel art: a texel magnified 3x stays a hard-edged square.
        .renderer = .{ .filter = .nearest, .clear_color = sky_colour },
    });
    errdefer view.destroy();

    var atlases: engine.AtlasSet(config) = .init(ctx.allocator, ctx.assets());
    errdefer atlases.deinit();

    for (backgrounds) |background| try ctx.assets().loadTexture(background.texture);
    errdefer for (backgrounds) |background| ctx.assets().unload(.{ .texture = background.texture });
    for (backgrounds) |background| try ctx.assets().waitUntilResident(.{ .texture = background.texture });

    var world: engine.EntityStore(Sprite) = .init(ctx.allocator);
    errdefer world.deinit();

    var physics: engine.physics.World(engine.EntityHandle) = .init(ctx.allocator);
    errdefer physics.deinit();
    var player: ?engine.EntityHandle = null;

    // Building the live world is game code: what an authored entity becomes is this app's decision.
    // One pass, because no sprite refers to another — the two-pass recipe in
    // `src/engine/scene/scene_test.zig` is what to copy the day one does.
    var level = try engine.scene.Scene(SceneSprite).loadAsset(config, ctx.allocator, ctx.assets(), asset_names.level);
    defer level.deinit();
    for (level.entities()) |authored| {
        const quad = try atlases.resolve(authored.sprite, scene_types.placement(authored));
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

    const marker = try atlases.resolve(.{ .atlas = asset_names.platformer, .name = try .fromText("pixel") }, .{
        .position = .{ .x = 0, .y = 0, .z = 0 },
        .world_per_pixel = scene_types.world_per_pixel,
    });

    return .{
        .runtime_ctx = ctx.*,
        .view = view,
        // `fixed_scale`, so resizing the window reveals more or less of the scene rather than
        // rescaling it.
        .camera = .init(.{ .projection = .{ .fixed_scale = scene_types.pixels_per_unit } }),
        .camera_control = .{ .pan_speed = 8, .zoom_range = .{ 12, 192 } },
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
    for (backgrounds) |background| self.runtime_ctx.assets().unload(.{ .texture = background.texture });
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
/// The spinning saw has a box collider, so its contacts exercise a rotating box against the player's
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
            .translation = .{ .x = b.position.x + contact.normal.x * 0.4, .y = b.position.y + contact.normal.y * 0.4, .z = 0.01 },
            .rotation = std.math.atan2(contact.normal.y, contact.normal.x),
            .scale = .{ .x = 0.8, .y = 0.08 },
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
    // Back to front. Resolved every frame, as assets are meant to be (see `Assets`); a layer that is
    // not resident is skipped rather than holding up the frame.
    for (backgrounds) |background| {
        var layer = background.layer;
        layer.texture = self.runtime_ctx.assets().texture(background.texture) orelse continue;
        try self.view.renderer.drawBackground(layer);
    }
    // The order quads are handed over in is not the order they are drawn in — `render` sorts by depth
    // and culls against the camera — so this walks the store however it likes.
    var it = self.world.constIterator();
    while (it.next()) |entry| try self.view.renderer.draw(entry.entity.quad);
    for (self.contact_markers.items) |bar| try self.view.renderer.draw(bar);
    try self.view.renderer.render(frame, self.camera);
}

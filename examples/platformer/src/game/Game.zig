//! The platformer example's game: a small platformer over a scene of the engine's components.
//!
//! An app (`application`): it declares the one canvas it draws to and is handed it, its input and the
//! device, and never makes a window. The runtime runs it alone (`src/root.zig`); the editor runs the
//! same type to play the scene it is editing. Either names the scene it starts on.
//!
//! What each callback does, and the engine API it does it with:
//! - `onInit` starts on the level, the one scene this game knows, refusing any other; `loadLevel`
//!   loads it (`engine.scene.loadAsset`), places every entity in the world
//!   (`engine.scene.Hierarchy`) and builds this game's live world from it: quads resolved through an
//!   `engine.AssetSet`, bodies in a `physics.World`, each tilemap's quads and merged colliders, each
//!   text's glyphs, lights and animations.
//! - `onUpdate` moves the player over `moveAndSlide`, steps the physics, decides what its contacts
//!   mean, advances the animations and has the camera follow the player (`camera.Follow`).
//! - `onRender` hands a `Renderer2D` the background layers, every quad and light, the physics view
//!   when it is on and the coin counter on the screen layer, then renders to the canvas's target.

const std = @import("std");
const engine = @import("egg-9");
const application = @import("application");
const math = engine.math;
const asset_names = @import("asset_names");

/// The **authored** scene: the engine's components, and nothing of this game's.
const Level = engine.scene.Scene;
const EntityUuid = engine.asset.EntityUuid;
/// The level's tagged entities, generated from the scene as asset names are from the registry:
/// retagging one in the scene breaks this build rather than losing it at run time.
const tagged = asset_names.level_entities;
/// A live entity's handle, which a contact hands back as its body's user.
const EntityHandle = engine.utils.SlotHandle(.entity);
const Physics = engine.physics.World(EntityHandle);

/// A **live** entity: what the frame works on, in whatever shape this game likes. The engine never
/// sees this type — `onRender` hands the renderer a copy of `quad`.
const Sprite = struct {
    /// `null` for a tilemap collider's entity, which draws nothing: the map's quads are in `tiles`.
    quad: ?engine.renderer2d.Renderer2D.Quad,
    spin_speed: f32,
    body: ?engine.physics.BodyHandle,
    role: ?Role,
    /// An animated sprite's clock and where it is drawn: its quad is re-resolved from the frame
    /// showing, each frame its own size and trim.
    animation: ?Animated = null,
    /// The light it carries, following it as it moves.
    light: ?engine.renderer2d.Renderer2D.PointLight = null,
    /// The drawn entity it is placed under in the scene, which it goes with: a coin's glow is taken
    /// with the coin. Placed once, at load: nothing in the level that has children moves.
    parent: ?EntityHandle = null,
};

/// A sprite's animation: its clock (`sprite.Playback`), the atlas its frames are in, and where they
/// are drawn.
const Animated = struct {
    playback: engine.renderer2d.sprite.Playback,
    atlas: engine.asset.AtlasHandle,
    placement: engine.renderer2d.sprite.Placement,
};

/// What an entity means to the game. The scene says what is there — a sprite, a body; this says what
/// touching it does. Live only: nothing of this game's is in a scene.
const Role = enum {
    /// Moved by the player's input.
    player,
    /// Collected on touch.
    coin,
    /// Sends the player back to the start on touch.
    hazard,
};

/// What a level entity is to this game, or `null` for scenery: the one-offs by tag, and every coin by
/// being an instance of the coin prefab — so a coin placed in the editor is one.
fn roleOf(uuid: EntityUuid, entity: Level.Entity) ?Role {
    if (uuid.eql(tagged.player)) return .player;
    if (uuid.eql(tagged.saw)) return .hazard;
    if (entity.prefab) |prefab| if (prefab.eql(asset_names.coin)) return .coin;
    return null;
}

/// Radians per second the saw turns, anticlockwise, sprite and body together. A scene holds the
/// engine's components only, so how fast the saw spins is this game's constant.
const saw_spin_speed: f32 = 3;

/// The player's movement state. Game code, not engine: how a character feels is the game's call, and
/// this is the part the physics deliberately leaves to it — the world answers where it can go
/// (`moveAndSlide`) and whether it is standing on something.
const Player = struct {
    entity: EntityHandle,
    body: engine.physics.BodyHandle,
    spawn: math.Vec2f,
    velocity: math.Vec2f = .{ .x = 0, .y = 0 },
    on_floor: bool = false,
    /// Seconds left in which a jump still counts as from the ground — grace after walking off a
    /// ledge, so a jump pressed a frame late is not lost.
    coyote: f32 = 0,
    /// Seconds left in which a jump pressed before landing still fires on landing.
    jump_buffer: f32 = 0,
    /// Seconds left of falling through one-way platforms, after down + jump.
    drop: f32 = 0,
    /// 1 facing right, -1 left: the sprite's x scale.
    facing: f32 = 1,
};

/// The player's animations, by the build's names for its atlas's frame tags: renaming a tag breaks
/// this build.
const player_animations = asset_names.platformer_animations;

// Movement tuning, in tiles and seconds. A jump of 13 tiles/s against 30 tiles/s² peaks at
// 13²/(2·30) = 2.8 tiles — onto the floating platforms, not over the crate stack.
const gravity: f32 = 30;
const run_speed: f32 = 6;
const ground_acceleration: f32 = 60;
const air_acceleration: f32 = 30;
const jump_speed: f32 = 13;
const max_fall_speed: f32 = 20;
/// Releasing jump while rising keeps this fraction of the upward speed: a tap is a hop.
const jump_cut: f32 = 0.45;
const coyote_time: f32 = 0.1;
const jump_buffer_time: f32 = 0.1;
const drop_time: f32 = 0.2;

/// Screen pixels per world unit at the starting zoom: three per art pixel, since the art is 16 to a
/// unit (`pixels_per_unit` in the registry) — a whole multiple, so nearest-filtered art pixels stay
/// square and even. Zooming away from it is allowed and uneven. The camera's, and so the game's: how
/// large the art is drawn in the world is the asset's, how much of the world fills the screen is this.
const screen_pixels_per_unit: f32 = 48;

/// What shows above the sky layer: its own top colour, so the sky has no edge to find.
const sky_colour = math.Color.fromSrgb8(74, 128, 214, 255);

/// The background layers, back to front. The sky barely moves and stops at the horizon (`repeat_y`);
/// the hills are bands scrolling at a quarter and half the camera's speed. Each tile is its texture
/// at the texture's own scale, 16 px to a world unit as the sprites are (`background.resolve`).
const backgrounds = [_]struct { texture: engine.asset.TextureHandle, placement: engine.renderer2d.background.Placement }{
    .{ .texture = asset_names.bg_sky, .placement = .{ .parallax = .{ .x = 0.05, .y = 0.05 }, .offset = .{ .x = 0, .y = -3 }, .repeat_y = false } },
    .{ .texture = asset_names.bg_hills_far, .placement = .{ .parallax = .{ .x = 0.25, .y = 0.25 }, .offset = .{ .x = 0, .y = -3 }, .repeat_y = false } },
    .{ .texture = asset_names.bg_hills_near, .placement = .{ .parallax = .{ .x = 0.5, .y = 0.5 }, .offset = .{ .x = 0, .y = -4.5 }, .repeat_y = false } },
};

const Game = @This();

/// One canvas, `.main` — a window under the runtime, the editor's viewport while it plays — drawn
/// on the GPU, stepped at 60 Hz, closing ends the game, and it starts on the scene its host names.
pub const declaration: application.Declaration = .{
    .canvases = &.{.main},
    .gpu = true,
    .time_step = application.hertz(60),
    .on_close = .quit,
    // Quads are built from the atlas once, at load: a reload would leave them naming destroyed pages.
    .reload_assets = false,
    .start_scene = true,
};

ctx: application.Context(declaration),
/// The renderer, owned here and handed its canvas's target each frame. It knows nothing of
/// windows.
renderer: engine.renderer2d.Renderer2D,
camera: engine.camera.Orthographic,
/// The scroll wheel zooms; the camera otherwise follows the player.
zoom: engine.camera.PanZoom,
/// Moves the camera when the player leaves a box around its centre, and keeps the view inside the
/// level's bounds.
follow: engine.camera.Follow,
/// Everything this game loaded — the scene's atlases, tilemaps and font, the background layers — one
/// reference each, given back together in `onDeinit`.
owned: engine.AssetSet,
/// The background layers, resolved once in `onInit` from `backgrounds` and drawn every frame, back
/// first.
layers: [backgrounds.len]engine.renderer2d.Renderer2D.BackgroundLayer,
/// The live world: one `Sprite` per entity in the scene, built in `onInit`. `Renderer2D` keeps
/// nothing between frames, so this is the single source of truth and `onRender` walks it.
world: engine.utils.SlotMap(.entity, Sprite),
/// Every tilemap's quads, one per non-empty cell, built once in `onInit` and drawn every frame.
/// Tiles never move, so they need no live entity each; a colliding tilemap's one live entity is what
/// its bodies name in contacts.
tiles: std.ArrayList(engine.renderer2d.Renderer2D.Quad),
/// Every text's glyphs, built once in `onInit` and drawn every frame, as tiles are: a sign does not
/// move.
lettering: std.ArrayList(engine.renderer2d.Renderer2D.Quad),
/// Every shape's quads, built once in `onInit` and drawn every frame, as text is: a shape here does not
/// move.
shapes: std.ArrayList(engine.renderer2d.Renderer2D.Quad),
/// One body per sprite that has a collider. Physics owns the positions of what it moves — the player
/// through `moveAndSlide`, crates through `step` — and `syncSprites` copies them back each update.
physics: Physics,
player: ?Player,
/// Below this the player has fallen out of the level and respawns.
kill_y: f32,
/// F1: the physics world drawn over the game — every collider, those touching, each contact's
/// normal (`physics.World.debugDraw`, through the renderer's `Lines`) — and a ray cast down from the
/// player to the ground under it (`drawGroundRay`).
debug: bool = false,
/// The last step's contacts, for the debug view. The world's own memory, valid until the next step,
/// which is the next update.
contacts: []const Physics.Contact = &.{},
/// Coins touched this update, removed after the contact loop.
collected: std.ArrayList(EntityHandle),
/// The level's coins, and how many are taken: the counter in the top-left corner.
coins_total: u32,
coins_taken: u32 = 0,

/// Start on `start_scene`: the level, the one scene this game has code for — any other, which the
/// editor plays when another scene is open, is `error.UnknownScene`. A game of several levels
/// switches here to each one's own load, and from one to the next itself.
pub fn onInit(self: *Game, ctx: application.Context(declaration), start_scene: engine.asset.SceneHandle) !void {
    if (!start_scene.eql(asset_names.level)) return error.UnknownScene;
    try self.loadLevel(ctx);
}

/// Load the level and build the live world from it. The level is dropped once built: nothing here
/// points into it.
fn loadLevel(self: *Game, ctx: application.Context(declaration)) !void {
    const allocator = ctx.allocator;

    // Loaded with each prefab instance made whole: a coin has the coin prefab's sprite and body.
    var level = try engine.scene.loadAsset(allocator, ctx.assets, asset_names.level);
    defer level.deinit();
    // Where each entity is in the world: its transform in its parent's, all the way up.
    var placed = try engine.scene.Hierarchy.build(allocator, &level, .fail);
    defer placed.deinit();

    var renderer = try engine.renderer2d.Renderer2D.init(allocator, ctx.gpu(), .{ .clear_color = .{ .float = sky_colour.toArray() } });
    errdefer renderer.deinit();
    // How the level is lit and tonemapped: its environment entity's — dusk — or none, unlit.
    renderer.environment = engine.scene.findEnvironment(&level) orelse .{};

    var owned: engine.AssetSet = .init(allocator, ctx.assets);
    errdefer owned.deinit();
    var layers: [backgrounds.len]engine.renderer2d.Renderer2D.BackgroundLayer = undefined;
    for (&layers, backgrounds) |*layer, background| layer.* = try engine.renderer2d.background.resolve(&owned, background.texture, background.placement);
    // The HUD's font, as the sign's: loaded here so the counter is drawn from the first frame.
    _ = try owned.loadFont(asset_names.inter);

    var world: engine.utils.SlotMap(.entity, Sprite) = .init(allocator);
    errdefer world.deinit();

    var physics: Physics = .init(allocator);
    errdefer physics.deinit();
    physics.gravity = .{ .x = 0, .y = -gravity };
    var player: ?Player = null;
    var tiles: std.ArrayList(engine.renderer2d.Renderer2D.Quad) = .empty;
    errdefer tiles.deinit(allocator);
    var lettering: std.ArrayList(engine.renderer2d.Renderer2D.Quad) = .empty;
    errdefer lettering.deinit(allocator);
    var shapes: std.ArrayList(engine.renderer2d.Renderer2D.Quad) = .empty;
    errdefer shapes.deinit(allocator);

    // Building the live world is game code: what an authored entity becomes is this game's
    // decision. Each is placed where the hierarchy puts it — a coin's glow, which its prefab puts under
    // it, among them; which is whose is linked after, once every drawn entity has its live handle,
    // since a child's uuid may sort before its parent's.
    //
    // Every drawn entity is a transform and a sprite, and may have a body. What it is to the game —
    // a role, a spin — is decided here, by its tag or its prefab.
    var handles: std.AutoHashMapUnmanaged(EntityUuid, EntityHandle) = .empty;
    defer handles.deinit(allocator);
    var drawn = level.constQuery(&.{ .transform, .sprite });
    while (drawn.next()) |authored| {
        const transform = placed.world(authored.uuid);
        const extras = level.entity(authored.uuid).?;
        const quad = try engine.renderer2d.sprite.resolve(&owned, authored.sprite.ref, authored.sprite.placeAt(transform));
        const role = roleOf(authored.uuid, extras);
        const spin_speed: f32 = if (authored.uuid.eql(tagged.saw)) saw_spin_speed else 0;
        const handle = try world.create(.{ .quad = quad, .spin_speed = spin_speed, .body = null, .role = role });
        try handles.put(allocator, authored.uuid, handle);
        // An animation the scene gives it — every coin, by its prefab — or, for the player, the game's.
        const playback: ?engine.renderer2d.sprite.Playback = if (extras.animation) |component|
            // An animation its atlas lacks is logged by the lookup; the sprite then stands still.
            engine.renderer2d.sprite.lookupAnimation(&owned, authored.sprite.ref, component) catch |err| switch (err) {
                error.UnknownAtlasAnimation => null,
                else => return err,
            }
        else if (role == .player)
            .{ .animation = player_animations.idle }
        else
            null;
        if (extras.light) |light| world.get(handle).?.light = light.placeAt(transform);
        if (playback) |clock| world.get(handle).?.animation = .{
            .playback = clock,
            .atlas = authored.sprite.ref.atlas,
            .placement = authored.sprite.placeAt(transform),
        };
        const position = transform.xy();
        if (extras.body) |desc| {
            const body = try physics.addFromDesc(desc, position, transform.rotation, transform.scale, handle);
            world.get(handle).?.body = body;
            if (role == .player and player == null) player = .{ .entity = handle, .body = body, .spawn = position };
        }
    }
    // Who goes with whom: a drawn entity's parent, when that is drawn too.
    var linked = handles.iterator();
    while (linked.next()) |entry| {
        const parent = placed.parent(entry.key_ptr.*) orelse continue;
        world.get(entry.value_ptr.*).?.parent = handles.get(parent) orelse continue;
    }

    // The tilemaps — the ground, the platforms, the grass. What one draws joins `tiles`.
    var maps = level.constQuery(&.{ .transform, .tilemap });
    while (maps.next()) |authored| {
        const map = try owned.loadTilemap(authored.tilemap.map);
        const cells = placed.world(authored.uuid).grid(map.cell_size);
        const quads = try engine.renderer2d.tilemap.buildQuads(allocator, &owned, map, cells);
        defer allocator.free(quads);
        try tiles.appendSlice(allocator, quads);
    }

    // The words the level writes — the sign under the planks.
    var written = level.constQuery(&.{ .transform, .text });
    while (written.next()) |authored| {
        const quads = try engine.renderer2d.text.buildQuads(allocator, &owned, authored.text.*, placed.world(authored.uuid));
        defer allocator.free(quads);
        try lettering.appendSlice(allocator, quads);
    }

    // The plain shapes the level draws.
    var shaped = level.constQuery(&.{ .transform, .shape });
    while (shaped.next()) |authored| {
        var buffer: [engine.renderer2d.shape.max_quads]engine.renderer2d.Renderer2D.Quad = undefined;
        try shapes.appendSlice(allocator, engine.renderer2d.shape.makeQuads(authored.shape.placeAt(placed.world(authored.uuid)), &buffer));
    }

    // What a tilemap collides as: its solid cells' merged bodies, all naming its one live entity.
    var solid_maps = level.constQuery(&.{ .transform, .tilemap_collider });
    while (solid_maps.next()) |authored| {
        const collider = authored.tilemap_collider.*;
        const map = try owned.loadTilemap(collider.map);
        const handle = try world.create(.{ .quad = null, .spin_speed = 0, .body = null, .role = null });
        const bodies = try engine.physics.tilemap.addBodies(EntityHandle, allocator, &physics, map, collider, placed.world(authored.uuid).grid(map.cell_size), handle);
        allocator.free(bodies);
    }

    // Everything the level draws: where the camera may go, and what falling out of it means.
    const level_bounds = engine.scene.measureDrawnBounds(&level, &placed, &owned);
    // `fixed_scale`, so a larger output reveals more of the level rather than rescaling it.
    var camera = engine.camera.Orthographic.init(.{ .projection = .{ .fixed_scale = screen_pixels_per_unit } });
    if (player) |p| camera.setTransform(.{ .translation = .{ .x = p.spawn.x, .y = p.spawn.y, .z = 0 }, .scale = .{ .x = 1, .y = 1 }, .rotation = 0 });

    self.* = .{
        .ctx = ctx,
        .renderer = renderer,
        .camera = camera,
        .zoom = .{ .zoom_range = .{ screen_pixels_per_unit / 4, screen_pixels_per_unit * 4 } },
        // Open sky above the level, so the camera may rise with a jump; nothing below the ground.
        .follow = .{ .dead_zone = .{ .x = 1.5, .y = 1 }, .bounds = .{
            .min = level_bounds.min,
            .max = .{ .x = level_bounds.max.x, .y = level_bounds.max.y + 6 },
        } },
        .owned = owned,
        .layers = layers,
        .world = world,
        .tiles = tiles,
        .lettering = lettering,
        .shapes = shapes,
        .physics = physics,
        .player = player,
        .kill_y = level_bounds.min.y - 4,
        .collected = .empty,
        .coins_total = countCoins(&world),
    };
}

pub fn onDeinit(self: *Game) void {
    const allocator = self.ctx.allocator;
    self.collected.deinit(allocator);
    self.physics.deinit();
    self.tiles.deinit(allocator);
    self.lettering.deinit(allocator);
    self.shapes.deinit(allocator);
    self.world.deinit();
    self.owned.deinit();
    self.renderer.deinit();
}

pub fn onUpdate(self: *Game, input: engine.Input, time_step: std.Io.Duration) !application.Request {
    // Asked of the host rather than done: the runtime ends the program, the editor stops playing.
    if (input.wasKeyPressed(.escape)) return .quit;

    const dt = engine.utils.time.seconds(time_step);
    self.zoom.apply(&self.camera, .{ .scroll = input.scrollDelta().y }, dt);
    if (input.wasKeyPressed(.f1)) self.debug = !self.debug;
    // The physics accuracy knob, live: fewer sub-steps is cheaper and squishier, more is firmer.
    if (input.wasKeyPressed(.left_bracket) or input.wasKeyPressed(.right_bracket)) {
        const substeps = self.physics.substeps;
        self.physics.substeps = if (input.wasKeyPressed(.right_bracket)) @min(substeps * 2, 16) else @max(substeps / 2, 1);
        std.log.info("physics: {} sub-steps per step", .{self.physics.substeps});
    }

    // The player first, so the step's contacts see where it moved to; then everything the physics
    // moves; then what touching things means.
    try self.movePlayer(input, dt);
    self.spinSprites(dt);
    const contacts = try self.physics.step(dt);
    self.contacts = contacts;
    try self.handleContacts(contacts);
    self.animateSprites(dt);
    self.syncSprites();

    if (self.player) |player| if (self.physics.get(player.body)) |body| {
        // The size the next frame is drawn at, so the camera keeps the level filling it.
        self.follow.update(&self.camera, body.position, try self.ctx.canvas(.main).framebufferSize(), dt);
    };
    return .none;
}

/// Platformer movement: run with acceleration, gravity, a jump with coyote time, a jump buffer and a
/// variable height, and down + jump to drop through a one-way platform. All of it is game code over
/// one engine call, `moveAndSlide`, which says where the player could go and whether it landed.
fn movePlayer(self: *Game, input: engine.Input, dt: f32) !void {
    const player = if (self.player) |*p| p else return;

    var direction: f32 = 0;
    if (input.anyDown(&.{ .left, .a })) direction -= 1;
    if (input.anyDown(&.{ .right, .d })) direction += 1;
    if (direction != 0) player.facing = direction;
    const acceleration = if (player.on_floor) ground_acceleration else air_acceleration;
    player.velocity.x = approach(player.velocity.x, direction * run_speed, acceleration * dt);

    // Both timers count down from the last moment the thing was true, so each grants a few frames of
    // grace in its own direction: a jump slightly after leaving the ground, or slightly before landing.
    player.coyote = if (player.on_floor) coyote_time else @max(player.coyote - dt, 0);
    player.jump_buffer = if (input.anyPressed(&jump_keys)) jump_buffer_time else @max(player.jump_buffer - dt, 0);
    player.drop = @max(player.drop - dt, 0);

    if (player.jump_buffer > 0 and player.on_floor and input.anyDown(&.{ .down, .s })) {
        player.drop = drop_time;
        player.jump_buffer = 0;
    } else if (player.jump_buffer > 0 and player.coyote > 0) {
        player.velocity.y = jump_speed;
        player.jump_buffer = 0;
        player.coyote = 0;
    }
    if (input.anyReleased(&jump_keys) and player.velocity.y > 0) player.velocity.y *= jump_cut;

    // Gravity is the game's to apply: the player is kinematic, so `step` does not move it.
    player.velocity.y = @max(player.velocity.y - gravity * dt, -max_fall_speed);

    const slide = try self.physics.moveAndSlide(player.body, player.velocity, dt, .{ .pass_one_way = player.drop > 0 });
    player.velocity = slide.velocity;
    player.on_floor = slide.on_floor;

    if (self.physics.get(player.body).?.position.y < self.kill_y) self.respawn();
}

fn respawn(self: *Game) void {
    const player = if (self.player) |*p| p else return;
    const body = self.physics.get(player.body) orelse return;
    body.position = player.spawn;
    body.velocity = .{ .x = 0, .y = 0 };
    player.* = .{ .entity = player.entity, .body = player.body, .spawn = player.spawn };
}

/// Spinning sprites turn, and a spinning body turns with its sprite. Only the rotation changes: the
/// translation and scale stay as `sprite.resolve` placed them, from the atlas sprite's untrimmed
/// bounds.
fn spinSprites(self: *Game, dt: f32) void {
    var it = self.world.iterator();
    while (it.next()) |entry| {
        const sprite = entry.value;
        if (sprite.spin_speed == 0) continue;
        const quad = if (sprite.quad) |*quad| quad else continue;
        quad.transform.rotation = @mod(quad.transform.rotation + sprite.spin_speed * dt, std.math.tau);
        if (sprite.body) |body| if (self.physics.get(body)) |b| {
            b.rotation = quad.transform.rotation;
        };
    }
}

/// Every animation's clock moves on.
fn animateSprites(self: *Game, dt: f32) void {
    var it = self.world.iterator();
    while (it.next()) |entry| if (entry.value.animation) |*animated| animated.playback.advance(dt);
}

/// What touching things means: coins are collected, hazards send the player back to the start. The
/// physics reports sensors' contacts and resolves nothing for them; this is where they mean something.
fn handleContacts(self: *Game, contacts: []const Physics.Contact) !void {
    const allocator = self.ctx.allocator;
    self.collected.clearRetainingCapacity();
    var hit_hazard = false;

    for (contacts) |contact| {
        const player = self.player orelse continue;
        const other = if (contact.users[0].eql(player.entity))
            contact.users[1]
        else if (contact.users[1].eql(player.entity))
            contact.users[0]
        else
            continue;
        const sprite = self.world.get(other) orelse continue;
        switch (sprite.role orelse continue) {
            .coin => try self.collected.append(allocator, other),
            .hazard => hit_hazard = true,
            .player => {},
        }
    }

    // After the loop: removing a body mid-loop would leave later contacts naming it.
    for (self.collected.items) |coin| {
        if (self.world.get(coin) == null) continue;
        try self.destroyWithChildren(coin);
        self.coins_taken += 1;
    }
    if (hit_hazard) self.respawn();
}

/// Take `handle` out of the world, its body with it, and everything placed under it — a coin's glow.
fn destroyWithChildren(self: *Game, handle: EntityHandle) !void {
    var children: std.ArrayList(EntityHandle) = .empty;
    defer children.deinit(self.ctx.allocator);
    var it = self.world.iterator();
    while (it.next()) |entry| if (entry.value.parent) |parent| {
        if (parent.eql(handle)) try children.append(self.ctx.allocator, entry.handle);
    };
    for (children.items) |child| try self.destroyWithChildren(child);
    if (self.world.get(handle).?.body) |body| self.physics.remove(body);
    self.world.destroy(handle);
}

/// Copy positions back from the physics, which owns them for everything it moves, dress the player
/// for its state, and draw each animated sprite as its frame shows.
fn syncSprites(self: *Game) void {
    var it = self.world.iterator();
    while (it.next()) |entry| {
        const sprite = entry.value;
        const body = self.physics.get(sprite.body orelse continue) orelse continue;
        if (body.kind == .static) continue;
        const quad = if (sprite.quad) |*quad| quad else continue;
        quad.transform.translation.x = body.position.x;
        quad.transform.translation.y = body.position.y;
        if (sprite.animation) |*animated| {
            animated.placement.position.x = body.position.x;
            animated.placement.position.y = body.position.y;
        }
        if (sprite.light) |*light| light.position = body.position;
    }

    if (self.player) |player| if (self.world.get(player.entity)) |sprite| if (sprite.animation) |*animated| {
        animated.playback.play(if (!player.on_floor) player_animations.jump else if (@abs(player.velocity.x) > 0.5) player_animations.run else player_animations.idle);
        animated.placement.scale.x = @abs(animated.placement.scale.x) * player.facing;
    };

    var animating = self.world.iterator();
    while (animating.next()) |entry| {
        const animated = if (entry.value.animation) |*animated| animated else continue;
        const atlas = self.owned.atlas(animated.atlas) orelse continue;
        const frame = animated.playback.findFrame(atlas) orelse continue;
        entry.value.quad = engine.renderer2d.sprite.resolveFrame(atlas, frame.index, animated.placement) orelse continue;
    }
}

pub fn onRender(self: *Game, frame: engine.rendering.Frame) !void {
    for (self.layers) |layer| try self.renderer.drawBackground(layer);
    // `render` sorts by depth, then `sort_order`, and culls against the camera, so the order quads
    // are handed over in matters only where both tie. Tiles are the backdrop at their depth
    // (`tilemap.backdrop_sort_order`): a crate on the ground, both at 0.5, is drawn over it.
    for (self.tiles.items) |tile| try self.renderer.draw(tile);
    for (self.lettering.items) |glyph| try self.renderer.draw(glyph);
    for (self.shapes.items) |quad| try self.renderer.draw(quad);
    var it = self.world.constIterator();
    while (it.next()) |entry| {
        if (entry.value.quad) |quad| try self.renderer.draw(quad);
        if (entry.value.light) |light| try self.renderer.drawLight(light);
    }
    if (self.debug) {
        try self.physics.debugDraw(self.contacts, self.renderer.lines(.{}), .{});
        try self.drawGroundRay();
    }
    try self.drawCounter();
    try self.renderer.render(frame, self.camera, try self.ctx.canvas(.main).target());
}

/// How far below the player the debug view looks for ground.
const ground_ray_length = 12;

/// A ray straight down from the player's centre (`physics.World.castRay`), past itself, to the first
/// solid thing under it — yellow to where it lands, with the surface's normal there; red at full
/// length over a drop.
fn drawGroundRay(self: *Game) !void {
    const player = self.player orelse return;
    const body = self.physics.get(player.body) orelse return;
    const lines = self.renderer.lines(.{ .width = 0.03 });
    const down = math.Vec2f{ .x = 0, .y = -ground_ray_length };
    const hit = self.physics.castRay(body.position, down, .{ .exclude = player.body }) orelse {
        try lines.drawLine(body.position, .{ .x = body.position.x, .y = body.position.y - ground_ray_length }, .red);
        return;
    };
    try lines.drawLine(body.position, hit.point, .yellow);
    try lines.drawArrow(hit.point, .{ .x = hit.point.x + hit.normal.x * 0.5, .y = hit.point.y + hit.normal.y * 0.5 }, .yellow);
}

/// The coin counter, in the screen layer: in the output's pixels, so it keeps to the top-left corner
/// whatever the camera does and however the window is sized — scaled by the display's content scale,
/// so it reads the same size on a dense display. A shadow behind it, one step farther.
fn drawCounter(self: *Game) !void {
    const font = self.owned.font(asset_names.inter) orelse return;
    const canvas = self.ctx.canvas(.main);
    const scale = (try canvas.contentScale()).y;
    const em = 22 * scale;
    var buffer: [32]u8 = undefined;
    const counter = try std.fmt.bufPrint(&buffer, "Coins {d}/{d}", .{ self.coins_taken, self.coins_total });
    // The text's origin is its first baseline, so it sits an ascent below the corner's margin.
    const at = engine.renderer2d.screen.locate(try canvas.framebufferSize(), .top_left, .{ .x = 16 * scale, .y = -16 * scale - font.layout.ascent * em });
    const shadow = 2 * scale;
    for ([_]struct { offset: math.Vec2f, depth: f32, color: math.Color }{
        .{ .offset = .{ .x = shadow, .y = -shadow }, .depth = 0.5, .color = .{ .r = 0, .g = 0, .b = 0, .a = 0.6 } },
        .{ .offset = .{ .x = 0, .y = 0 }, .depth = 0, .color = .white },
    }) |layer| {
        _ = try engine.renderer2d.text.draw(&self.renderer, font, counter, .{
            .transform = .{ .translation = .{ .x = at.x + layer.offset.x, .y = at.y + layer.offset.y, .z = layer.depth }, .scale = .{ .x = 1, .y = 1 }, .rotation = 0 },
            .size = em,
            .color = layer.color,
            .layer = .screen,
        });
    }
}

/// How many of the live world's entities are coins.
fn countCoins(world: *const engine.utils.SlotMap(.entity, Sprite)) u32 {
    var count: u32 = 0;
    var it = world.constIterator();
    while (it.next()) |entry| {
        if (entry.value.role == .coin) count += 1;
    }
    return count;
}

/// The keys that jump.
const jump_keys = [_]engine.Input.Key{ .space, .up, .w };

/// `value` moved toward `target` by at most `max_change`.
fn approach(value: f32, target: f32, max_change: f32) f32 {
    return value + std.math.clamp(target - value, -max_change, max_change);
}

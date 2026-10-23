//! The platformer example's game: a small platformer over a scene of the engine's components.
//!
//! An app (`application`): it declares the one canvas it draws to and is handed it, its input and the
//! device, and never makes a window. The runtime runs it alone (`src/root.zig`); the editor runs the
//! same type to play the scene it is editing. Either names the scene it starts on.
//!
//! The level is staged by the engine (`engine.scene.Stage`): everything it draws and collides —
//! sprites and their animations, tiles, text, lights, bodies, its backdrops and environment — built,
//! kept and drawn by entity. What is this game's is what the level means:
//! - `onInit` starts on the level, the one scene this game knows, refusing any other, and stages it.
//! - `onUpdate` moves the player over `moveAndSlide`, spins the saw, updates the stage, decides what
//!   the contacts mean — coins, the saw — dresses the player for its state and has the camera follow
//!   it (`camera.Follow`).
//! - `onRender` draws the stage, the physics view when it is on and the coin counter on the screen
//!   layer, then renders to the canvas's target.

const std = @import("std");
const engine = @import("egg-9");
const application = @import("application");
const math = engine.math;
const asset_names = @import("asset_names");

const EntityUuid = engine.asset.EntityUuid;
const Stage = engine.scene.Stage;
/// The level's tagged entities, generated from the scene as asset names are from the registry:
/// retagging one in the scene breaks this build rather than losing it at run time.
const tagged = asset_names.level_entities;

/// What an entity means to the game. The scene says what is there — a sprite, a body; this says what
/// touching it does.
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
fn findRole(level: *const engine.scene.Scene, uuid: EntityUuid) ?Role {
    if (uuid.eql(tagged.player)) return .player;
    if (uuid.eql(tagged.saw)) return .hazard;
    if (level.constGet(uuid, .prefab)) |prefab| if (prefab.eql(asset_names.coin)) return .coin;
    return null;
}

/// Radians per second the saw turns, anticlockwise, sprite and body together. A scene holds the
/// engine's components only, so how fast the saw spins is this game's constant.
const saw_spin_speed: f32 = 3;

/// The player's movement state. Game code, not engine: how a character feels is the game's call, and
/// this is the part the physics deliberately leaves to it — the world answers where it can go
/// (`moveAndSlide`) and whether it is standing on something.
const Player = struct {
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

// Movement tuning, in tiles and seconds. A jump of 13 tiles/s against the level's gravity of 30
// tiles/s² peaks at 13²/(2·30) = 2.8 tiles — onto the floating platforms, not over the crate stack.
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
/// The level, staged: what it draws and collides, by entity, and the camera it starts with.
stage: Stage,
/// The HUD's font, which no entity of the level names.
hud: engine.AssetSet,
/// The scroll wheel zooms; the camera otherwise follows the player.
zoom: engine.camera.PanZoom,
/// Moves the camera when the player leaves a box around its centre, and keeps the view inside the
/// level's bounds.
follow: engine.camera.Follow,
player: ?Player,
/// Below this the player has fallen out of the level and respawns.
kill_y: f32,
/// F1: the physics world drawn over the game — every collider, those touching, each contact's
/// normal (`physics.World.debugDraw`, through the renderer's `Lines`) — and a ray cast down from the
/// player to the ground under it (`drawGroundRay`).
debug: bool = false,
/// The last update's contacts, for the debug view. The world's own memory, valid until the next
/// update.
contacts: []const Stage.Physics.Contact = &.{},
/// Coins touched this update, removed after the contact loop.
collected: std.ArrayList(EntityUuid),
/// The level's coins, and how many are taken: the counter in the top-left corner.
coins_total: u32,
coins_taken: u32 = 0,

/// Start on `start_scene`: the level, the one scene this game has code for — any other is
/// `error.UnknownScene`.
pub fn onInit(self: *Game, ctx: application.Context(declaration), start_scene: engine.asset.SceneHandle) !void {
    if (!start_scene.eql(asset_names.level)) return error.UnknownScene;
    try self.loadLevel(ctx);
}

/// Stage the level, and find what this game moves in it: the player.
fn loadLevel(self: *Game, ctx: application.Context(declaration)) !void {
    const allocator = ctx.allocator;
    var stage = try Stage.load(allocator, ctx.assets, asset_names.level);
    errdefer stage.deinit();
    var renderer = try engine.renderer2d.Renderer2D.init(allocator, ctx.gpu(), .{});
    errdefer renderer.deinit();
    var hud: engine.AssetSet = .init(allocator, ctx.assets);
    errdefer hud.deinit();
    _ = try hud.loadFont(asset_names.inter);

    // The player's animation is the game's, chosen by its state each update.
    stage.play(tagged.player, player_animations.idle);
    const player: ?Player = if (stage.find(tagged.player)) |actor| if (actor.body) |body| .{ .body = body, .spawn = actor.position } else null else null;

    var coins: u32 = 0;
    var instances = engine.scene.findInstances(&stage.scene, asset_names.coin);
    while (instances.next()) |_| coins += 1;

    const scale = stage.camera.projection.fixed_scale;
    self.* = .{
        .ctx = ctx,
        .renderer = renderer,
        .stage = stage,
        .hud = hud,
        .zoom = .{ .zoom_range = .{ scale / 4, scale * 4 } },
        // Open sky above the level, so the camera may rise with a jump; nothing below the ground.
        .follow = .{ .dead_zone = .{ .x = 1.5, .y = 1 }, .bounds = .{
            .min = stage.bounds.min,
            .max = .{ .x = stage.bounds.max.x, .y = stage.bounds.max.y + 6 },
        } },
        .player = player,
        .kill_y = stage.bounds.min.y - 4,
        .collected = .empty,
        .coins_total = coins,
    };
}

pub fn onDeinit(self: *Game) void {
    self.collected.deinit(self.ctx.allocator);
    self.hud.deinit();
    self.stage.deinit();
    self.renderer.deinit();
}

pub fn onUpdate(self: *Game, input: engine.Input, time_step: std.Io.Duration) !application.Request {
    // Asked of the host rather than done: the runtime ends the program, the editor stops playing.
    if (input.wasKeyPressed(.escape)) return .quit;

    const dt = engine.utils.time.seconds(time_step);
    self.zoom.apply(&self.stage.camera, .{ .scroll = input.scrollDelta().y }, dt);
    if (input.wasKeyPressed(.f1)) self.debug = !self.debug;
    // The physics accuracy knob, live: fewer sub-steps is cheaper and squishier, more is firmer.
    if (input.wasKeyPressed(.left_bracket) or input.wasKeyPressed(.right_bracket)) {
        const substeps = self.stage.world.substeps;
        self.stage.world.substeps = if (input.wasKeyPressed(.right_bracket)) @min(substeps * 2, 16) else @max(substeps / 2, 1);
        std.log.info("physics: {} sub-steps per step", .{self.stage.world.substeps});
    }

    // The player first, so the step's contacts see where it moved to; then everything the physics
    // moves; then what touching things means.
    try self.movePlayer(input, dt);
    self.spinSaw(dt);
    self.dressPlayer();
    const contacts = try self.stage.update(dt);
    self.contacts = contacts;
    try self.handleContacts(contacts);

    if (self.player) |player| if (self.stage.world.get(player.body)) |body| {
        // The size the next frame is drawn at, so the camera keeps the level filling it.
        self.follow.update(&self.stage.camera, body.position, try self.ctx.canvas(.main).framebufferSize(), dt);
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

    // Gravity is the game's to apply, the level's: the player is kinematic, so `step` does not move it.
    player.velocity.y = @max(player.velocity.y + self.stage.world.gravity.y * dt, -max_fall_speed);

    const world = &self.stage.world;
    const slide = try world.moveAndSlide(player.body, player.velocity, dt, .{ .pass_one_way = player.drop > 0 });
    player.velocity = slide.velocity;
    player.on_floor = slide.on_floor;

    if (world.get(player.body).?.position.y < self.kill_y) self.respawn();
}

fn respawn(self: *Game) void {
    const player = if (self.player) |*p| p else return;
    const body = self.stage.world.get(player.body) orelse return;
    body.position = player.spawn;
    body.velocity = .{ .x = 0, .y = 0 };
    player.* = .{ .body = player.body, .spawn = player.spawn };
}

/// The saw turns, its body with its sprite. Only the rotation changes: the translation and scale stay
/// as the stage placed them, from the atlas sprite's untrimmed bounds.
fn spinSaw(self: *Game, dt: f32) void {
    const saw = self.stage.find(tagged.saw) orelse return;
    const quad = if (saw.quad) |*quad| quad else return;
    quad.transform.rotation = @mod(quad.transform.rotation + saw_spin_speed * dt, std.math.tau);
    if (saw.body) |handle| if (self.stage.world.get(handle)) |body| {
        body.rotation = quad.transform.rotation;
    };
}

/// The player's animation for its state, and facing the way it runs.
fn dressPlayer(self: *Game) void {
    const player = self.player orelse return;
    const actor = self.stage.find(tagged.player) orelse return;
    const animated = if (actor.animation) |*animated| animated else return;
    animated.playback.play(if (!player.on_floor) player_animations.jump else if (@abs(player.velocity.x) > 0.5) player_animations.run else player_animations.idle);
    animated.placement.scale.x = @abs(animated.placement.scale.x) * player.facing;
}

/// What touching things means: coins are collected, hazards send the player back to the start. The
/// physics reports sensors' contacts and resolves nothing for them; this is where they mean something.
fn handleContacts(self: *Game, contacts: []const Stage.Physics.Contact) !void {
    const allocator = self.ctx.allocator;
    self.collected.clearRetainingCapacity();
    var hit_hazard = false;

    for (contacts) |contact| {
        const other = if (contact.users[0].eql(tagged.player))
            contact.users[1]
        else if (contact.users[1].eql(tagged.player))
            contact.users[0]
        else
            continue;
        switch (findRole(&self.stage.scene, other) orelse continue) {
            .coin => try self.collected.append(allocator, other),
            .hazard => hit_hazard = true,
            .player => {},
        }
    }

    // After the loop: removing a body mid-loop would leave later contacts naming it.
    for (self.collected.items) |coin| {
        if (self.stage.find(coin) == null) continue;
        // With what is placed under it: its glow.
        self.stage.remove(coin);
        self.coins_taken += 1;
    }
    if (hit_hazard) self.respawn();
}

pub fn onRender(self: *Game, frame: engine.rendering.Frame) !void {
    try self.stage.draw(&self.renderer);
    if (self.debug) {
        try self.stage.world.debugDraw(self.contacts, self.renderer.lines(.{}), .{});
        try self.drawGroundRay();
    }
    try self.drawCounter();
    try self.renderer.render(frame, self.stage.camera, try self.ctx.canvas(.main).target());
}

/// How far below the player the debug view looks for ground.
const ground_ray_length = 12;

/// A ray straight down from the player's centre (`physics.World.castRay`), past itself, to the first
/// solid thing under it — yellow to where it lands, with the surface's normal there; red at full
/// length over a drop.
fn drawGroundRay(self: *Game) !void {
    const player = self.player orelse return;
    const body = self.stage.world.get(player.body) orelse return;
    const lines = self.renderer.lines(.{ .width = 0.03 });
    const down = math.Vec2f{ .x = 0, .y = -ground_ray_length };
    const hit = self.stage.world.castRay(body.position, down, .{ .exclude = player.body }) orelse {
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
    const font = self.hud.font(asset_names.inter) orelse return;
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

/// The keys that jump.
const jump_keys = [_]engine.Input.Key{ .space, .up, .w };

/// `value` moved toward `target` by at most `max_change`.
fn approach(value: f32, target: f32, max_change: f32) f32 {
    return value + std.math.clamp(target - value, -max_change, max_change);
}

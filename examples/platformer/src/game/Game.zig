//! The platformer example's game: a small platformer over a scene of the engine's components.
//!
//! An app (`application`): it declares the one canvas it draws to and is handed it, its input and the
//! device, and never makes a window. The runtime runs it alone (`src/root.zig`); the editor runs the
//! same type to play the scene it is editing. Either names the scene it starts on.
//!
//! The scene is loaded into the engine's live world (`engine.World2D.load`) — every sprite, animator,
//! light, text, tile and body — which simulates and draws it. What is this game's is what the level
//! means, kept here as the game's own data keyed by the world's ids: the player it moves, the coins it
//! counts — the level's `coins` collection — and the saw that sends the player back. On another scene
//! none of them is found, and the scene runs as it is.
//! - `onInit` loads the scene and finds what this game gives meaning to, by the uuids the build
//!   generates from the scene.
//! - `onUpdate` slides the player (`World2D.moveAndSlide`), tells its animator how it moves, steps the
//!   world, decides what the contacts mean — coins, the saw — and has the camera follow the player.
//! - `onRender` draws the physics view when it is on, then renders the world to the canvas.

const std = @import("std");
const engine = @import("egg-9");
const application = @import("application");
const math = engine.math;
const asset_names = @import("asset_names");

const World2D = engine.World2D;

/// The level's tagged entities, generated from the scene as asset names are from the registry:
/// retagging one in the scene breaks this build rather than losing it at run time.
const tagged = asset_names.level_entities;
/// The level's coins, in the order the scene's `coins` collection lists them.
const coin_uuids = asset_names.level_collections.coins;
/// The player's animator's parameters, each an id typed by its kind.
const player_parameters = asset_names.player_animator_parameters;

/// The player: its entity, which has a body, where it starts, and how it is moving.
const Player = struct {
    entity: World2D.Id,
    spawn: math.Transform2D,
    motion: Motion = .{},
};

/// The player's movement state. Game code, not engine: how a character feels is the game's call, and
/// this is the part the physics deliberately leaves to it — the world answers where it can go
/// (`moveAndSlide`) and whether it is standing on something.
const Motion = struct {
    velocity: math.Vec2f = .{ .x = 0, .y = 0 },
    on_floor: bool = false,
    /// Seconds left in which a jump still counts as from the ground — grace after walking off a
    /// ledge, so a jump pressed a frame late is not lost.
    coyote: f32 = 0,
    /// Seconds left in which a jump pressed before landing still fires on landing.
    jump_buffer: f32 = 0,
    /// Seconds left of falling through one-way platforms, after down + jump.
    drop: f32 = 0,
    /// 1 facing right, -1 left: the sign of the entity's x scale.
    facing: f32 = 1,
};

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
    // A world keeps its drawables resolved from the assets it loaded: a reload would leave them
    // naming destroyed pages.
    .reload_assets = false,
    .start_scene = true,
};

ctx: application.Context(declaration),
/// Draws the world, which borrows it: made before the world and freed after it, and never moved
/// while the world is alive.
renderer: engine.renderer2d.Renderer2D,
/// The scene, live: its entities, the systems they move in, and its drawables in `renderer`.
world: World2D,
/// The scroll wheel zooms; the camera otherwise follows the player.
zoom: engine.camera.PanZoom2D,
/// Moves the camera when the player leaves a box around its center, and keeps the view inside the
/// level's bounds.
follow: engine.camera.Follow2D,
player: ?Player,
/// Sends the player back to the start on touch.
hazard: ?World2D.Id,
/// Each coin of the `coins` collection while it is in the world: collected on touch, then `null`.
coins: [coin_uuids.len]?World2D.Id,
/// The entity in the corner the coins are counted in, a text.
counter: ?World2D.Id,
/// Below this the player has fallen out of the level and respawns.
kill_y: f32,
/// F1: the physics drawn over the game (`world.drawDebug`) and a ray cast down from the player
/// to the ground under it (`drawGroundRay`).
debug: bool = false,
/// How many coins the level has, and how many are taken: the counter in the top-left corner.
coins_total: usize,
coins_taken: usize = 0,

/// What counting the coins taken fails with: writing the counter's string, and setting it.
const CountError = std.fmt.BufPrintError || engine.renderer2d.Renderer2D.SetStringError;

/// What each callback can fail with: making the renderer and loading the level, then counting its
/// coins; moving and animating the player, stepping the world and counting coins taken; drawing the
/// physics view and the world.
pub const InitError = engine.renderer2d.Renderer2D.InitError || World2D.LoadError || CountError;
pub const UpdateError = World2D.SlideError || engine.animation.AnimatorSet.ParameterError || engine.WindowSystem.Canvas.Error || CountError;
pub const RenderError = std.mem.Allocator.Error || World2D.RenderError;

pub fn onInit(self: *Game, ctx: application.Context(declaration), start_scene: engine.asset.SceneHandle) InitError!void {
    self.ctx = ctx;
    // Made in place: the world keeps a pointer to the renderer.
    self.renderer = try .init(ctx.allocator, ctx.gpu(), .{});
    errdefer self.renderer.deinit();
    self.world = try .load(ctx.allocator, ctx.assets, &self.renderer, start_scene);
    errdefer self.world.deinit();
    const world = &self.world;

    // The player is the tagged entity, moved by its body: without one it is scenery.
    const player: ?Player = if (world.findByUuid(tagged.player)) |id| player: {
        const entity = world.get(id).?;
        if (entity.instance.body == null) break :player null;
        break :player .{ .entity = id, .spawn = entity.transform };
    } else null;
    var coins: [coin_uuids.len]?World2D.Id = undefined;
    var coins_total: usize = 0;
    for (&coins, coin_uuids) |*coin, uuid| {
        coin.* = world.findByUuid(uuid);
        if (coin.* != null) coins_total += 1;
    }

    const zoom = world.camera.zoomScalar();
    self.zoom = .{ .zoom_range = .{ zoom / 4, zoom * 4 } };
    // Open sky above the level, so the camera may rise with a jump; nothing below the ground.
    self.follow = .{ .dead_zone = .{ .x = 1.5, .y = 1 }, .bounds = .{
        .min = world.bounds.min,
        .max = .{ .x = world.bounds.max.x, .y = world.bounds.max.y + 6 },
    } };
    self.player = player;
    self.hazard = world.findByUuid(tagged.saw);
    self.coins = coins;
    self.counter = world.findByUuid(tagged.coin_counter);
    self.kill_y = world.bounds.min.y - 4;
    self.debug = false;
    self.coins_total = coins_total;
    self.coins_taken = 0;
    try self.countCoins();
}

pub fn onDeinit(self: *Game) void {
    // The world first: it takes its drawables out of the renderer.
    self.world.deinit();
    self.renderer.deinit();
}

pub fn onUpdate(self: *Game, input: engine.Input, time_step: std.Io.Duration) UpdateError!application.Request {
    // Asked of the host rather than done: the runtime ends the program, the editor stops playing.
    if (input.wasKeyPressed(.escape)) return .quit;

    const dt = engine.utils.time.seconds(time_step);
    const world = &self.world;
    // The world's step begins the game's: physics stepped, what it draws following what the physics
    // moved; then what touching things means, and the player's move — so a frame drawn between steps
    // draws all of it from where it was as the step began.
    try world.update(dt);
    try self.handleContacts(world.contacts);
    try self.movePlayer(input, dt);
    try self.animatePlayer();

    if (input.wasKeyPressed(.f1)) self.debug = !self.debug;
    // The physics accuracy knob, live: fewer sub-steps is cheaper and squishier, more is firmer.
    if (input.wasKeyPressed(.left_bracket) or input.wasKeyPressed(.right_bracket)) {
        const substeps = world.physics.substeps;
        world.physics.substeps = if (input.wasKeyPressed(.right_bracket)) @min(substeps * 2, 16) else @max(substeps / 2, 1);
        std.log.info("physics: {} sub-steps per step", .{world.physics.substeps});
    }

    // The camera last, after everything it follows has moved.
    self.zoom.apply(&world.camera, .{ .scroll = input.scrollDelta().y }, dt);
    if (self.findPlayer()) |entity| {
        // The size the next frame is drawn at, so the camera keeps the level filling it.
        self.follow.update(&world.camera, entity.transform.xy(), try self.ctx.canvas(.main).framebufferSize(), dt);
    }
    return .none;
}

/// Platformer movement: run with acceleration, gravity, a jump with coyote time, a jump buffer and a
/// variable height, and down + jump to drop through a one-way platform. All of it is game code over
/// one engine call, `moveAndSlide`, which says where the player could go and whether it landed.
fn movePlayer(self: *Game, input: engine.Input, dt: f32) !void {
    const player = if (self.player) |*player| player else return;
    const motion = &player.motion;

    var direction: f32 = 0;
    if (input.isAnyDown(&.{ .left, .a })) direction -= 1;
    if (input.isAnyDown(&.{ .right, .d })) direction += 1;
    if (direction != 0) motion.facing = direction;
    const acceleration = if (motion.on_floor) ground_acceleration else air_acceleration;
    motion.velocity.x = approach(motion.velocity.x, direction * run_speed, acceleration * dt);

    // Both timers count down from the last moment the thing was true, so each grants a few frames of
    // grace in its own direction: a jump slightly after leaving the ground, or slightly before landing.
    motion.coyote = if (motion.on_floor) coyote_time else @max(motion.coyote - dt, 0);
    motion.jump_buffer = if (input.wasAnyPressed(&jump_keys)) jump_buffer_time else @max(motion.jump_buffer - dt, 0);
    motion.drop = @max(motion.drop - dt, 0);

    if (motion.jump_buffer > 0 and motion.on_floor and input.isAnyDown(&.{ .down, .s })) {
        motion.drop = drop_time;
        motion.jump_buffer = 0;
    } else if (motion.jump_buffer > 0 and motion.coyote > 0) {
        motion.velocity.y = jump_speed;
        motion.jump_buffer = 0;
        motion.coyote = 0;
    }
    if (input.wasAnyReleased(&jump_keys) and motion.velocity.y > 0) motion.velocity.y *= jump_cut;

    // Gravity is the game's to apply, the level's: the player is kinematic, so `step` does not move it.
    motion.velocity.y = @max(motion.velocity.y + self.world.physics.gravity.y * dt, -max_fall_speed);

    const slide = try self.world.moveAndSlide(player.entity, motion.velocity, dt, .{ .pass_one_way = motion.drop > 0 });
    motion.velocity = slide.velocity;
    motion.on_floor = slide.on_floor;

    if (self.world.get(player.entity).?.transform.position.y < self.kill_y) self.respawn();
}

/// The player back at the start, standing still, facing as it started — there at once, not drawn
/// sweeping back across the level.
fn respawn(self: *Game) void {
    const player = if (self.player) |*p| p else return;
    self.world.teleport(player.entity, player.spawn);
    player.motion = .{};
}

/// The player's entity — its transform, its handles, among them its body, which it always has — or
/// `null` with no player.
fn findPlayer(self: *const Game) ?*const World2D.Entity {
    const player = self.player orelse return null;
    return self.world.get(player.entity);
}

/// What the player's animator plays follows from how it moves — the animator's transitions say which
/// animation is which — and the player faces the way it runs.
fn animatePlayer(self: *Game) !void {
    const player = self.player orelse return;
    const motion = player.motion;
    const entity = self.world.get(player.entity) orelse return;
    if (entity.instance.animator) |animator| {
        try self.world.animators.setBool(animator, player_parameters.grounded, motion.on_floor);
        try self.world.animators.setFloat(animator, player_parameters.speed, @abs(motion.velocity.x));
    }
    var faced = entity.transform;
    faced.scale.x = @abs(faced.scale.x) * motion.facing;
    if (faced.scale.x != entity.transform.scale.x) self.world.place(player.entity, faced);
}

/// What touching things means: coins are collected, with what is under them; the hazard sends the
/// player back to the start. The physics reports sensors' contacts and resolves nothing for them;
/// this is where they mean something.
fn handleContacts(self: *Game, contacts: []const World2D.Physics.Contact) !void {
    const player = self.player orelse return;
    for (contacts) |contact| {
        const other = contact.other(player.entity) orelse continue;
        if (self.hazard) |hazard| if (other.eql(hazard)) {
            self.respawn();
            continue;
        };
        for (&self.coins) |*coin| {
            const id = coin.* orelse continue;
            if (!id.eql(other)) continue;
            // Cleared on the first contact, so a second contact with the same coin counts nothing.
            coin.* = null;
            _ = self.world.remove(id);
            self.coins_taken += 1;
            try self.countCoins();
        }
    }
}

/// The counter in the corner says how many coins are taken.
fn countCoins(self: *Game) !void {
    const entity = self.world.get(self.counter orelse return) orelse return;
    const text = entity.instance.text orelse return;
    var buffer: [32]u8 = undefined;
    const counted = try std.fmt.bufPrint(&buffer, "Coins {d}/{d}", .{ self.coins_taken, self.coins_total });
    try self.world.renderer.setString(text, counted);
}

pub fn onRender(self: *Game, frame: engine.rendering.Frame, step_fraction: f32) RenderError!void {
    if (self.debug) {
        try self.world.drawDebug(.{}, .{});
        try self.drawGroundRay();
    }
    try self.world.render(frame, self.ctx.canvas(.main), step_fraction);
}

/// How far below the player the debug view looks for ground.
const ground_ray_length = 12;

/// A ray straight down from the player's center (`physics2d.Simulation.castRay`), past itself, to the
/// first solid thing under it — yellow to where it lands, with the surface's normal there; red at full
/// length over a drop.
fn drawGroundRay(self: *Game) !void {
    const player = self.findPlayer() orelse return;
    const from = player.transform.xy();
    const lines = self.world.renderer.lines(.{ .width = 0.03 });
    const down = math.Vec2f{ .x = 0, .y = -ground_ray_length };
    const hit = self.world.physics.castRay(from, down, .{ .exclude = player.instance.body.? }) orelse {
        try lines.drawLine(from, .{ .x = from.x, .y = from.y - ground_ray_length }, .red);
        return;
    };
    try lines.drawLine(from, hit.point, .yellow);
    try lines.drawArrow(hit.point, .{ .x = hit.point.x + hit.normal.x * 0.5, .y = hit.point.y + hit.normal.y * 0.5 }, .yellow);
}

/// The keys that jump.
const jump_keys = [_]engine.Input.Key{ .space, .up, .w };

/// `value` moved toward `target` by at most `max_change`.
fn approach(value: f32, target: f32, max_change: f32) f32 {
    return value + std.math.clamp(target - value, -max_change, max_change);
}

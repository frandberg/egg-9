//! The platformer example's game: a small platformer over a scene of the engine's components.
//!
//! An app (`application`): it declares the one canvas it draws to and is handed it, its input and the
//! device, and never makes a window. The runtime runs it alone (`src/root.zig`); the editor runs the
//! same type to play the scene it is editing. Either names the scene it starts on.
//!
//! The level is a scene the engine's entity system loads and spawns into its systems
//! (`engine.Entities.load`) — every sprite, animator, light, text, tile and body — each entity
//! holding its role. What is this game's is what the level means:
//! - `onInit` starts on the level, the one scene this game knows, refusing any other, and loads it.
//! - `onUpdate` moves the player over `moveAndSlide`, tells its animator how it moves, steps the level,
//!   decides what the contacts mean — coins, the saw — and has the camera follow the player.
//! - `onRender` draws the physics view when it is on, then renders the level to the canvas's target.
//!
//! The saw turns, the coins spin and the counter in the corner is drawn by the level's own data.

const std = @import("std");
const engine = @import("egg-9");
const application = @import("application");
const math = engine.math;
const asset_names = @import("asset_names");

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

/// The level: its scene and its entities, each with its role, `null` for scenery, beside what the
/// engine keeps of it.
const Level = engine.Entities(?Role);

/// What a level entity is to this game: the one-offs by tag, and every coin by being an instance of the
/// coin prefab — so a coin placed in the editor is one.
fn findRole(_: void, authored: Level.Scene.Authored) !?Role {
    if (authored.uuid.eql(tagged.player)) return .player;
    if (authored.uuid.eql(tagged.saw)) return .hazard;
    if (authored.components.prefab) |prefab| if (prefab.eql(asset_names.coin)) return .coin;
    return null;
}

/// The player: its entity, which has a body, where it starts, and how it is moving.
const Player = struct {
    entity: Level.Id,
    spawn: math.Vec2f,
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
    // Quads are built from the atlas once, at load: a reload would leave them naming destroyed pages.
    .reload_assets = false,
    .start_scene = true,
};

ctx: application.Context(declaration),
/// The renderer, owned here and handed its canvas's target each frame. It knows nothing of
/// windows.
renderer: engine.renderer2d.Renderer2D,
/// The level: its entities, each with its role, and its scene — its systems, its settings and its
/// camera.
level: Level,
/// The scroll wheel zooms; the camera otherwise follows the player.
zoom: engine.camera.PanZoom,
/// Moves the camera when the player leaves a box around its centre, and keeps the view inside the
/// level's bounds.
follow: engine.camera.Follow,
player: ?Player,
/// The entity in the corner the coins are counted in, a text.
counter: ?Level.Id,
/// Below this the player has fallen out of the level and respawns.
kill_y: f32,
/// F1: the physics world drawn over the game (`level.scene.drawDebug`) and a ray cast down from the player
/// to the ground under it (`drawGroundRay`).
debug: bool = false,
/// The level's coins, and how many are taken: the counter in the top-left corner.
coins_total: usize,
coins_taken: usize = 0,

/// Start on `start_scene`: the level, the one scene this game has code for — any other is
/// `error.UnknownScene`.
pub fn onInit(self: *Game, ctx: application.Context(declaration), start_scene: engine.asset.SceneHandle) !void {
    if (!start_scene.eql(asset_names.level)) return error.UnknownScene;
    try self.loadLevel(ctx);
}

/// Load the level and spawn it, and find what this game moves in it: the player.
fn loadLevel(self: *Game, ctx: application.Context(declaration)) !void {
    const allocator = ctx.allocator;
    var level = try Level.load(allocator, ctx.assets, asset_names.level, {}, findRole);
    errdefer level.deinit();
    var renderer = try engine.renderer2d.Renderer2D.init(allocator, ctx.gpu(), .{});
    errdefer renderer.deinit();

    // The player is the tagged entity, moved by its body: without one it is scenery.
    const player: ?Player = if (level.findByUuid(tagged.player)) |id| player: {
        const entity = level.get(id).?;
        if (entity.instance.body == null) break :player null;
        break :player .{ .entity = id, .spawn = entity.transform.xy() };
    } else null;

    const scene = &level.scene;
    const scale = scene.camera.projection.fixed_scale;
    self.* = .{
        .ctx = ctx,
        .renderer = renderer,
        .level = level,
        .zoom = .{ .zoom_range = .{ scale / 4, scale * 4 } },
        // Open sky above the level, so the camera may rise with a jump; nothing below the ground.
        .follow = .{ .dead_zone = .{ .x = 1.5, .y = 1 }, .bounds = .{
            .min = scene.bounds.min,
            .max = .{ .x = scene.bounds.max.x, .y = scene.bounds.max.y + 6 },
        } },
        .player = player,
        .counter = level.findByUuid(tagged.coin_counter),
        .kill_y = scene.bounds.min.y - 4,
        .coins_total = engine.scene.findInstances(&scene.data, asset_names.coin).count(),
    };
    try self.countCoins();
}

pub fn onDeinit(self: *Game) void {
    self.level.deinit();
    self.renderer.deinit();
}

pub fn onUpdate(self: *Game, input: engine.Input, time_step: std.Io.Duration) !application.Request {
    // Asked of the host rather than done: the runtime ends the program, the editor stops playing.
    if (input.wasKeyPressed(.escape)) return .quit;

    const dt = engine.utils.time.seconds(time_step);
    const scene = &self.level.scene;
    self.zoom.apply(&scene.camera, .{ .scroll = input.scrollDelta().y }, dt);
    if (input.wasKeyPressed(.f1)) self.debug = !self.debug;
    // The physics accuracy knob, live: fewer sub-steps is cheaper and squishier, more is firmer.
    if (input.wasKeyPressed(.left_bracket) or input.wasKeyPressed(.right_bracket)) {
        const substeps = scene.world.substeps;
        scene.world.substeps = if (input.wasKeyPressed(.right_bracket)) @min(substeps * 2, 16) else @max(substeps / 2, 1);
        std.log.info("physics: {} sub-steps per step", .{scene.world.substeps});
    }

    // The player first, so the step's contacts see where it moved to; then the level stepped, what
    // it draws following what the physics moved; then what touching things means.
    try self.movePlayer(input, dt);
    try self.animatePlayer();
    try self.handleContacts(try self.level.update(dt));

    if (self.findPlayerBody()) |body| {
        // The size the next frame is drawn at, so the camera keeps the level filling it.
        self.follow.update(&scene.camera, body.position, try self.ctx.canvas(.main).framebufferSize(), dt);
    }
    return .none;
}

/// Platformer movement: run with acceleration, gravity, a jump with coyote time, a jump buffer and a
/// variable height, and down + jump to drop through a one-way platform. All of it is game code over
/// one engine call, `moveAndSlide`, which says where the player could go and whether it landed.
fn movePlayer(self: *Game, input: engine.Input, dt: f32) !void {
    const motion = if (self.player) |*player| &player.motion else return;
    const body = (self.findPlayer() orelse return).body.?;

    var direction: f32 = 0;
    if (input.anyDown(&.{ .left, .a })) direction -= 1;
    if (input.anyDown(&.{ .right, .d })) direction += 1;
    if (direction != 0) motion.facing = direction;
    const acceleration = if (motion.on_floor) ground_acceleration else air_acceleration;
    motion.velocity.x = approach(motion.velocity.x, direction * run_speed, acceleration * dt);

    // Both timers count down from the last moment the thing was true, so each grants a few frames of
    // grace in its own direction: a jump slightly after leaving the ground, or slightly before landing.
    motion.coyote = if (motion.on_floor) coyote_time else @max(motion.coyote - dt, 0);
    motion.jump_buffer = if (input.anyPressed(&jump_keys)) jump_buffer_time else @max(motion.jump_buffer - dt, 0);
    motion.drop = @max(motion.drop - dt, 0);

    if (motion.jump_buffer > 0 and motion.on_floor and input.anyDown(&.{ .down, .s })) {
        motion.drop = drop_time;
        motion.jump_buffer = 0;
    } else if (motion.jump_buffer > 0 and motion.coyote > 0) {
        motion.velocity.y = jump_speed;
        motion.jump_buffer = 0;
        motion.coyote = 0;
    }
    if (input.anyReleased(&jump_keys) and motion.velocity.y > 0) motion.velocity.y *= jump_cut;

    // Gravity is the game's to apply, the level's: the player is kinematic, so `step` does not move it.
    const world = &self.level.scene.world;
    motion.velocity.y = @max(motion.velocity.y + world.gravity.y * dt, -max_fall_speed);

    const slide = try world.moveAndSlide(body, motion.velocity, dt, .{ .pass_one_way = motion.drop > 0 });
    motion.velocity = slide.velocity;
    motion.on_floor = slide.on_floor;

    if (world.get(body).?.position.y < self.kill_y) self.respawn();
}

/// The player back at the start, standing still: its body moved, and what it draws with it on the
/// next step.
fn respawn(self: *Game) void {
    const player = if (self.player) |*p| p else return;
    const body = self.findPlayerBody() orelse return;
    body.position = player.spawn;
    body.velocity = .{ .x = 0, .y = 0 };
    player.motion = .{};
}

/// The player's handles into the level's systems — its body, which it always has, its animator — or
/// `null` with no player.
fn findPlayer(self: *const Game) ?Level.Instance {
    const player = self.player orelse return null;
    return (self.level.get(player.entity) orelse return null).instance;
}

fn findPlayerBody(self: *const Game) ?*Level.Scene.Physics.Body {
    return self.level.scene.world.get((self.findPlayer() orelse return null).body.?);
}

/// What the player's animator plays follows from how it moves — the level's transitions say which
/// animation is which — and the player faces the way it runs.
fn animatePlayer(self: *Game) !void {
    const player = self.player orelse return;
    const motion = player.motion;
    const entity = self.level.get(player.entity) orelse return;
    if (entity.instance.animator) |animator| {
        try self.level.scene.animators.set(animator, .{ .grounded = motion.on_floor, .speed = @abs(motion.velocity.x) });
    }
    var faced = entity.transform;
    faced.scale.x = @abs(faced.scale.x) * motion.facing;
    if (faced.scale.x != entity.transform.scale.x) try self.level.place(player.entity, faced);
}

/// What touching things means: coins are collected, with what is under them; hazards send the player
/// back to the start. The physics reports sensors' contacts and resolves nothing for them; this is
/// where they mean something.
fn handleContacts(self: *Game, contacts: []const Level.Scene.Physics.Contact) !void {
    const player = self.player orelse return;
    for (contacts) |contact| {
        const other = contact.other(player.entity) orelse continue;
        const role = (self.level.get(other) orelse continue).data orelse continue;
        switch (role) {
            // A second contact with a coin already taken removes nothing.
            .coin => if (self.level.remove(other)) {
                self.coins_taken += 1;
                try self.countCoins();
            },
            .hazard => self.respawn(),
            .player => {},
        }
    }
}

/// The counter in the corner says how many coins are taken.
fn countCoins(self: *Game) !void {
    var buffer: [32]u8 = undefined;
    const counted = try std.fmt.bufPrint(&buffer, "Coins {d}/{d}", .{ self.coins_taken, self.coins_total });
    const text = (self.level.get(self.counter orelse return) orelse return).instance.text orelse return;
    try self.level.scene.texts.setString(&self.level.scene.assets, text, counted);
}

pub fn onRender(self: *Game, frame: engine.rendering.Frame) !void {
    if (self.debug) {
        try self.level.scene.drawDebug(&self.renderer);
        try self.drawGroundRay();
    }
    try self.level.scene.render(frame, &self.renderer, self.ctx.canvas(.main));
}

/// How far below the player the debug view looks for ground.
const ground_ray_length = 12;

/// A ray straight down from the player's centre (`physics.World.castRay`), past itself, to the first
/// solid thing under it — yellow to where it lands, with the surface's normal there; red at full
/// length over a drop.
fn drawGroundRay(self: *Game) !void {
    const body = self.findPlayerBody() orelse return;
    const lines = self.renderer.lines(.{ .width = 0.03 });
    const down = math.Vec2f{ .x = 0, .y = -ground_ray_length };
    const hit = self.level.scene.world.castRay(body.position, down, .{ .exclude = self.findPlayer().?.body.? }) orelse {
        try lines.drawLine(body.position, .{ .x = body.position.x, .y = body.position.y - ground_ray_length }, .red);
        return;
    };
    try lines.drawLine(body.position, hit.point, .yellow);
    try lines.drawArrow(hit.point, .{ .x = hit.point.x + hit.normal.x * 0.5, .y = hit.point.y + hit.normal.y * 0.5 }, .yellow);
}

/// The keys that jump.
const jump_keys = [_]engine.Input.Key{ .space, .up, .w };

/// `value` moved toward `target` by at most `max_change`.
fn approach(value: f32, target: f32, max_change: f32) f32 {
    return value + std.math.clamp(target - value, -max_change, max_change);
}

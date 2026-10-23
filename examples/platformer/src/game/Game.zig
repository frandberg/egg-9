//! The platformer example's game: a small platformer over a scene of the engine's components.
//!
//! An app (`application`): it declares the one canvas it draws to and is handed it, its input and the
//! device, and never makes a window. The runtime runs it alone (`src/root.zig`); the editor runs the
//! same type to play the scene it is editing. Either names the scene it starts on.
//!
//! The level is a scene the engine loads (`engine.scene.load`) and spawns into its systems — every
//! sprite, animator, light, text, tile and body — with the game's entities in an `Entities` store,
//! each holding its role. What is this game's is what the level means:
//! - `onInit` starts on the level, the one scene this game knows, refusing any other, and spawns it.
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

/// The game's entities: each its role, `null` for scenery, beside what the engine keeps of it.
const Entities = engine.scene.Entities(?Role);
const Scene = Entities.Scene;

/// What a level entity is to this game: the one-offs by tag, and every coin by being an instance of the
/// coin prefab — so a coin placed in the editor is one.
fn findRole(_: void, authored: Scene.Authored) !?Role {
    if (authored.uuid.eql(tagged.player)) return .player;
    if (authored.uuid.eql(tagged.saw)) return .hazard;
    if (authored.components.prefab) |prefab| if (prefab.eql(asset_names.coin)) return .coin;
    return null;
}

/// The player's movement state. Game code, not engine: how a character feels is the game's call, and
/// this is the part the physics deliberately leaves to it — the world answers where it can go
/// (`moveAndSlide`) and whether it is standing on something.
const Player = struct {
    entity: Entities.Id,
    body: engine.physics.BodyHandle,
    /// Its sprite's animator, told how it moves; `null` for a player drawn without one.
    animator: ?engine.renderer2d.sprite.AnimatorSet.Handle,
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
/// The level: its systems, its settings and its camera.
level: Scene,
/// The level's entities, each with its role.
entities: Entities,
/// The scroll wheel zooms; the camera otherwise follows the player.
zoom: engine.camera.PanZoom,
/// Moves the camera when the player leaves a box around its centre, and keeps the view inside the
/// level's bounds.
follow: engine.camera.Follow,
player: ?Player,
/// The text in the corner the coins are counted in.
counter: ?engine.renderer2d.text.TextSet.Handle,
/// Below this the player has fallen out of the level and respawns.
kill_y: f32,
/// F1: the physics world drawn over the game (`Scene.drawDebug`) and a ray cast down from the player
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
    var level = try engine.scene.load(Entities.Id, allocator, ctx.assets, asset_names.level);
    errdefer level.deinit();
    var entities = try Entities.spawn(allocator, &level, {}, findRole);
    errdefer entities.deinit();
    var renderer = try engine.renderer2d.Renderer2D.init(allocator, ctx.gpu(), .{});
    errdefer renderer.deinit();

    const player: ?Player = if (entities.findByUuid(tagged.player)) |id| player: {
        const entity = entities.get(id).?;
        break :player .{ .entity = id, .body = entity.instance.body orelse break :player null, .animator = entity.instance.animator, .spawn = entity.transform.xy() };
    } else null;
    const counter = if (entities.findByUuid(tagged.coin_counter)) |id| entities.get(id).?.instance.text else null;

    const scale = level.camera.projection.fixed_scale;
    self.* = .{
        .ctx = ctx,
        .renderer = renderer,
        .level = level,
        .entities = entities,
        .zoom = .{ .zoom_range = .{ scale / 4, scale * 4 } },
        // Open sky above the level, so the camera may rise with a jump; nothing below the ground.
        .follow = .{ .dead_zone = .{ .x = 1.5, .y = 1 }, .bounds = .{
            .min = level.bounds.min,
            .max = .{ .x = level.bounds.max.x, .y = level.bounds.max.y + 6 },
        } },
        .player = player,
        .counter = counter,
        .kill_y = level.bounds.min.y - 4,
        .coins_total = engine.scene.findInstances(&level.data, asset_names.coin).count(),
    };
    try self.countCoins();
}

pub fn onDeinit(self: *Game) void {
    self.entities.deinit();
    self.level.deinit();
    self.renderer.deinit();
}

pub fn onUpdate(self: *Game, input: engine.Input, time_step: std.Io.Duration) !application.Request {
    // Asked of the host rather than done: the runtime ends the program, the editor stops playing.
    if (input.wasKeyPressed(.escape)) return .quit;

    const dt = engine.utils.time.seconds(time_step);
    self.zoom.apply(&self.level.camera, .{ .scroll = input.scrollDelta().y }, dt);
    if (input.wasKeyPressed(.f1)) self.debug = !self.debug;
    // The physics accuracy knob, live: fewer sub-steps is cheaper and squishier, more is firmer.
    if (input.wasKeyPressed(.left_bracket) or input.wasKeyPressed(.right_bracket)) {
        const substeps = self.level.world.substeps;
        self.level.world.substeps = if (input.wasKeyPressed(.right_bracket)) @min(substeps * 2, 16) else @max(substeps / 2, 1);
        std.log.info("physics: {} sub-steps per step", .{self.level.world.substeps});
    }

    // The player first, so the step's contacts see where it moved to; then everything the physics
    // moves, and what is drawn carried after it; then what touching things means.
    try self.movePlayer(input, dt);
    try self.animatePlayer();
    const contacts = try self.level.update(dt);
    try self.entities.syncBodies(&self.level);
    try self.handleContacts(contacts);

    if (self.player) |player| if (self.level.world.get(player.body)) |body| {
        // The size the next frame is drawn at, so the camera keeps the level filling it.
        self.follow.update(&self.level.camera, body.position, try self.ctx.canvas(.main).framebufferSize(), dt);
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
    player.velocity.y = @max(player.velocity.y + self.level.world.gravity.y * dt, -max_fall_speed);

    const world = &self.level.world;
    const slide = try world.moveAndSlide(player.body, player.velocity, dt, .{ .pass_one_way = player.drop > 0 });
    player.velocity = slide.velocity;
    player.on_floor = slide.on_floor;

    if (world.get(player.body).?.position.y < self.kill_y) self.respawn();
}

fn respawn(self: *Game) void {
    const player = if (self.player) |*p| p else return;
    const body = self.level.world.get(player.body) orelse return;
    body.position = player.spawn;
    body.velocity = .{ .x = 0, .y = 0 };
    player.* = .{ .entity = player.entity, .body = player.body, .animator = player.animator, .spawn = player.spawn };
}

/// What the player's animator plays follows from how it moves — the level's transitions say which
/// animation is which — and the player faces the way it runs.
fn animatePlayer(self: *Game) !void {
    const player = self.player orelse return;
    if (player.animator) |animator| {
        try self.level.animators.set(animator, "grounded", .{ .bool = player.on_floor });
        try self.level.animators.set(animator, "speed", .{ .float = @abs(player.velocity.x) });
    }
    const entity = self.entities.get(player.entity) orelse return;
    var faced = entity.transform;
    faced.scale.x = @abs(faced.scale.x) * player.facing;
    if (faced.scale.x != entity.transform.scale.x) try self.entities.place(&self.level, player.entity, faced);
}

/// What touching things means: coins are collected, with what is under them; hazards send the player
/// back to the start. The physics reports sensors' contacts and resolves nothing for them; this is
/// where they mean something.
fn handleContacts(self: *Game, contacts: []const Scene.Physics.Contact) !void {
    const player = self.player orelse return;
    for (contacts) |contact| {
        const other = contact.other(player.entity) orelse continue;
        const role = (self.entities.get(other) orelse continue).data orelse continue;
        switch (role) {
            // A second contact with a coin already taken removes nothing.
            .coin => if (self.entities.remove(&self.level, other)) {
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
    try self.level.texts.setString(&self.level.assets, self.counter orelse return, counted);
}

pub fn onRender(self: *Game, frame: engine.rendering.Frame) !void {
    if (self.debug) {
        try self.level.drawDebug(&self.renderer);
        try self.drawGroundRay();
    }
    try self.level.render(frame, &self.renderer, self.ctx.canvas(.main));
}

/// How far below the player the debug view looks for ground.
const ground_ray_length = 12;

/// A ray straight down from the player's centre (`physics.World.castRay`), past itself, to the first
/// solid thing under it — yellow to where it lands, with the surface's normal there; red at full
/// length over a drop.
fn drawGroundRay(self: *Game) !void {
    const player = self.player orelse return;
    const body = self.level.world.get(player.body) orelse return;
    const lines = self.renderer.lines(.{ .width = 0.03 });
    const down = math.Vec2f{ .x = 0, .y = -ground_ray_length };
    const hit = self.level.world.castRay(body.position, down, .{ .exclude = player.body }) orelse {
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

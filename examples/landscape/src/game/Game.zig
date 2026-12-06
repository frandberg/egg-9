//! Landscape: the game, an app — a large terrain of rolling hills and ridges, strewn with boulders, to
//! walk across or fly over. It declares what it needs — one canvas drawn on the GPU, a 60 Hz step,
//! closing ends it, a scene to start on — and whatever runs it provides it.
//!
//! It loads the scene it starts on into a live 3D world (`engine.World3D.load`) drawn by a renderer of
//! its own, and walks the tagged `player` across it in first person: the right mouse button held to
//! look, W, A, S and D along the ground where it faces, Space to jump. Its body is a kinematic capsule
//! slid over the terrain's own triangles (`World3D.moveAndSlide`). F2 flies the camera instead, fast, to
//! see the terrain and the boulders from far off (`engine.camera.Fly3D`: W, A, S, D, Q and E); F2 again
//! walks from where the player stood. F1 shows the physics as lines; F3 logs what the last frame cost.
//! A scene with no player — one the editor plays — is flown.

const std = @import("std");
const engine = @import("egg-9");
const application = @import("application");
/// Every asset and tagged entity of the registry, by name: `asset_names.landscape` is the scene.
const asset_names = @import("asset_names");

const math = engine.math;
const World3D = engine.World3D;
const Renderer3D = engine.renderer3d.Renderer3D;

const Game = @This();

pub const declaration: application.Declaration = .{
    .canvases = &.{.main},
    .gpu = true,
    .time_step = application.hertz(60),
    .on_close = .quit,
    .reload_assets = false,
    // Its host names the scene it starts on: the program's (`src/root.zig`).
    .start_scene = true,
};

/// How the player moves. Game code, not engine: how a walk feels is the game's call.
const walk_speed: f32 = 6;
const jump_speed: f32 = 5;
/// Where the eyes are above the feet, the entity's position.
const eye_height: f32 = 1.6;
/// Radians per pixel the cursor turns the view.
const look_speed: f32 = 0.003;
const max_pitch = std.math.degreesToRadians(89.0);
const slide: World3D.Physics.SlideOptions = .{ .step_height = 0.35, .snap_distance = 0.5 };
/// Below the lowest valley: off the terrain's edge.
const fallen_below: f32 = -60;

/// The player: its entity, which has a body, where it starts, which way it looks, and how fast it falls.
const Player = struct {
    entity: World3D.Id,
    spawn: math.Transform3D,
    /// About the world's up, from +z toward +x.
    yaw: f32 = 0,
    /// Up from level.
    pitch: f32 = 0,
    /// Up the world's y, meters a second: what gravity and a jump change.
    fall_speed: f32 = 0,
    on_floor: bool = false,
};

ctx: application.Context(declaration),
/// Draws the world, which borrows it: made before the world and freed after it, and never moved while
/// the world is alive. Measuring, so F3 has times to log.
renderer: Renderer3D,
/// The scene, live: its entities, their drawables in `renderer` and their bodies.
world: World3D,
player: ?Player,
/// Whether the camera flies rather than walking with the player.
flying: bool = false,
/// How the camera flies: fast, over a terrain half a kilometer across.
fly: engine.camera.Fly3D = .{ .move_speed = 40 },
/// Whether the physics is drawn: every collider, what touches, and each touch's normal.
show_physics: bool = false,

/// What each callback can fail with: making the renderer and loading the scene, sliding the player and
/// stepping the world, then drawing it.
pub const InitError = Renderer3D.InitError || World3D.LoadError;
pub const UpdateError = World3D.SlideError || World3D.UpdateError || engine.Gpu.Context.Error;
pub const RenderError = std.mem.Allocator.Error || World3D.RenderError;

pub fn onInit(self: *Game, ctx: application.Context(declaration), start_scene: engine.asset.SceneHandle) InitError!void {
    self.* = .{ .ctx = ctx, .renderer = undefined, .world = undefined, .player = null };
    // Made in place: the world keeps a pointer to the renderer.
    self.renderer = try .init(ctx.allocator, ctx.gpu(), .{ .measure = true });
    errdefer self.renderer.deinit();
    self.world = try .load(ctx.allocator, ctx.assets, &self.renderer, start_scene);
    // The player is the tagged entity, moved by its body: without one it is scenery.
    if (self.world.findByUuid(asset_names.landscape_entities.player)) |id| {
        const entity = self.world.get(id).?;
        if (entity.instance.body != null) {
            const looking = entity.transform.forward();
            self.player = .{ .entity = id, .spawn = entity.transform, .yaw = std.math.atan2(looking.x, looking.z) };
        }
    }
}

pub fn onDeinit(self: *Game) void {
    // The world first: it takes its drawables out of the renderer.
    self.world.deinit();
    self.renderer.deinit();
}

pub fn onUpdate(self: *Game, input: engine.Input, time_step: std.Io.Duration) UpdateError!application.Request {
    // Asked of the host rather than done: the runtime ends the program.
    if (input.wasKeyPressed(.escape)) return .quit;
    if (input.wasKeyPressed(.f1)) self.show_physics = !self.show_physics;
    if (input.wasKeyPressed(.f2)) self.flying = !self.flying;
    if (input.wasKeyPressed(.f3)) try self.logStats();
    const dt = engine.utils.time.seconds(time_step);
    // The world's step begins the game's, so a frame drawn between steps draws the walk and the camera
    // from where they were as the step began.
    try self.world.update(dt);
    const player = if (self.player) |*player| player else {
        self.fly.update(&self.world.camera, input, dt);
        return .none;
    };
    if (self.flying) {
        self.fly.update(&self.world.camera, input, dt);
        return .none;
    }
    try self.walk(player, input, dt);
    self.world.camera.setTransform(.{
        .position = math.Vector.add(self.world.get(player.entity).?.transform.position, .{ .x = 0, .y = eye_height, .z = 0 }),
        .rotation = facing(player.*),
    });
    return .none;
}

/// The player turned by the cursor while the right button is held, and slid along the ground where it
/// faces, falling by the scene's gravity and jumping from a floor.
fn walk(self: *Game, player: *Player, input: engine.Input, dt: f32) UpdateError!void {
    if (input.isMouseButtonDown(.right)) {
        const delta = input.cursorDelta();
        player.yaw += delta.x * look_speed;
        // A target's pixels count down; looking up is the cursor moving up.
        player.pitch = std.math.clamp(player.pitch - delta.y * look_speed, -max_pitch, max_pitch);
    }
    // Along the ground where it faces: its yaw alone, so looking down walks no slower.
    const ahead: math.Vec3f = .{ .x = @sin(player.yaw), .y = 0, .z = @cos(player.yaw) };
    const right: math.Vec3f = .{ .x = @cos(player.yaw), .y = 0, .z = -@sin(player.yaw) };
    var wish: math.Vec3f = .{ .x = 0, .y = 0, .z = 0 };
    if (input.isKeyDown(.w)) wish = math.Vector.add(wish, ahead);
    if (input.isKeyDown(.s)) wish = math.Vector.sub(wish, ahead);
    if (input.isKeyDown(.d)) wish = math.Vector.add(wish, right);
    if (input.isKeyDown(.a)) wish = math.Vector.sub(wish, right);
    if (math.Vector.length(wish) > 0) wish = math.Vector.mulScalar(math.Vector.normalize(wish), walk_speed);

    player.fall_speed += self.world.physics.gravity.y * dt;
    if (player.on_floor and input.wasKeyPressed(.space)) player.fall_speed = jump_speed;
    const moved = try self.world.moveAndSlide(player.entity, .{ .x = wish.x, .y = player.fall_speed, .z = wish.z }, dt, slide);
    // Landing, or a ceiling, takes the fall away.
    player.fall_speed = moved.velocity.y;
    player.on_floor = moved.on_floor;
    // Off the terrain's edge: back to the start, at once.
    if (self.world.get(player.entity).?.transform.position.y < fallen_below) {
        self.world.teleport(player.entity, player.spawn);
        player.fall_speed = 0;
    }
}

/// Which way the player looks: its yaw about the world's up, then its pitch about its own right — a
/// negative turn about +x, raising +z toward +y.
fn facing(player: Player) math.Quat {
    return math.Quat.fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, player.yaw).mul(.fromAxisAngle(.{ .x = 1, .y = 0, .z = 0 }, -player.pitch));
}

/// What the newest measured frame cost on the GPU, pass by pass, and what the last one drew.
fn logStats(self: *Game) engine.Gpu.Context.Error!void {
    const stats = try self.renderer.readStats();
    const counts = stats.counts;
    std.log.info("drawn {d} submeshes ({d} triangles) and {d} by their clusters, {d} culled; shadow {d} and {d} by their clusters", .{
        counts.forward.drawn,
        counts.forward.triangles,
        counts.forward.clustered,
        counts.forward.culled,
        counts.shadow.drawn,
        counts.shadow.clustered,
    });
    for (std.enums.values(Renderer3D.Pass)) |pass| if (stats.gpu_times.get(pass)) |time| {
        std.log.info("  {t}: {d:.3} ms", .{ pass, @as(f64, @floatFromInt(time.nanoseconds)) / std.time.ns_per_ms });
    };
}

pub fn onRender(self: *Game, frame: engine.rendering.Frame, step_fraction: f32) RenderError!void {
    // Drawn for this frame alone, before the world draws it.
    if (self.show_physics) try self.world.drawDebug(.{}, 2);
    try self.world.render(frame, self.ctx.canvas(.main), step_fraction);
}

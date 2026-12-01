//! Courtyard: the game, an app — a 3D scene to fly around. It declares what it needs — one canvas drawn
//! on the GPU, a 60 Hz step, closing ends it, a scene to start on — and whatever runs it provides it.
//!
//! It loads the scene it starts on into a live 3D world (`engine.World3D.load`) — every mesh and light,
//! the scene's camera, environment and clear colour — drawn by a renderer of its own, and moves the
//! camera with `engine.camera.Fly3D`: W, A, S and D along the view, Q and E down and up, the right
//! mouse button held to look.

const std = @import("std");
const engine = @import("egg-9");
const application = @import("application");
/// Every asset and tagged entity of the registry, by name: `asset_names.courtyard` is the scene.
const asset_names = @import("asset_names");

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

ctx: application.Context(declaration),
/// Draws the world, which borrows it: made before the world and freed after it, and never moved while
/// the world is alive.
renderer: engine.renderer3d.Renderer3D,
/// The scene, live: its entities and its drawables in `renderer`.
world: engine.World3D,
/// How the camera flies.
fly: engine.camera.Fly3D = .{},

/// What each callback can fail with: making the renderer and loading the scene, then drawing it.
pub const InitError = engine.renderer3d.Renderer3D.InitError || engine.World3D.LoadError;
pub const UpdateError = error{};
pub const RenderError = engine.World3D.RenderError;

pub fn onInit(self: *Game, ctx: application.Context(declaration), start_scene: engine.asset.SceneHandle) InitError!void {
    self.* = .{ .ctx = ctx, .renderer = undefined, .world = undefined };
    // Made in place: the world keeps a pointer to the renderer.
    self.renderer = try .init(ctx.allocator, ctx.gpu(), .{});
    errdefer self.renderer.deinit();
    self.world = try .load(ctx.allocator, ctx.assets, &self.renderer, start_scene);
}

pub fn onDeinit(self: *Game) void {
    // The world first: it takes its drawables out of the renderer.
    self.world.deinit();
    self.renderer.deinit();
}

pub fn onUpdate(self: *Game, input: engine.Input, time_step: std.Io.Duration) UpdateError!application.Request {
    // Asked of the host rather than done: the runtime ends the program.
    if (input.wasKeyPressed(.escape)) return .quit;
    self.fly.update(&self.world.camera, input, engine.utils.time.seconds(time_step));
    return .none;
}

pub fn onRender(self: *Game, frame: engine.rendering.Frame) RenderError!void {
    try self.world.render(frame, self.ctx.canvas(.main));
}

//! The platformer example's game: the level, loaded into the engine's live world, simulated and drawn —
//! the common case, an app with no logic of its own.
//!
//! An app (`application`): it declares the one canvas it draws to and is handed it, its input and the
//! device, and never makes a window. The runtime runs it alone (`src/root.zig`); the editor runs the
//! same type to play the scene it is editing. Either names the scene it starts on.
//!
//! - `onInit` makes the renderer and loads the scene it starts on into a world drawn by it
//!   (`engine.World.load`): every sprite, animator, light, text, tile and body.
//! - `onUpdate` steps the world: the crates fall, the saw turns, the coins spin.
//! - `onRender` renders the world to the canvas.

const std = @import("std");
const engine = @import("egg-9");
const application = @import("application");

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
world: engine.World,

pub fn onInit(self: *Game, ctx: application.Context(declaration), start_scene: engine.asset.SceneHandle) !void {
    self.ctx = ctx;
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

pub fn onUpdate(self: *Game, input: engine.Input, time_step: std.Io.Duration) !application.Request {
    // Asked of the host rather than done: the runtime ends the program, the editor stops playing.
    if (input.wasKeyPressed(.escape)) return .quit;
    try self.world.update(engine.utils.time.seconds(time_step));
    return .none;
}

pub fn onRender(self: *Game, frame: engine.rendering.Frame) !void {
    try self.world.render(frame, self.ctx.canvas(.main));
}

//! The default program around a game: `Shell(desc)` runs one game alone in a window.
//!
//! A module of its own because it is the one piece that needs both sides: the engine's game interface
//! (`egg-9`) and the runtime's application contract (`application`). In the engine, the engine would
//! name the runtime's contract; in `application`, the runtime would depend on the engine. Above both,
//! neither does. See `CLAUDE.md` beside this file.

const std = @import("std");
const engine = @import("egg-9");
const application = @import("application");

const game = engine.game;
const scene = engine.scene;

/// What a shell runs and how.
pub const Desc = struct {
    /// The game type: see `engine.game` for what it declares.
    game: type,
    /// The app's platform: a window system, and a GPU with rendering and presentation — a game draws,
    /// so a shell refuses a config without them.
    config: application.Config,
    window: engine.WindowSystem.WindowSpec,
    /// The scene the game starts in, loaded from the built assets.
    scene: engine.asset.SceneHandle,
};

/// The program that runs one game alone: an `Application` owning a window and its surface, which loads
/// the scene, hosts the game (`Hosted`), feeds it every event its window gets and the window's size,
/// renders it to the surface, and quits when the window closes or the game asks to.
///
/// **A provided default, not a requirement.** It is an ordinary `Application` written against the
/// game's public interface, so a project wanting more — a settings screen before the game, fullscreen,
/// a second window — writes its own the same way. The editor is one: it hosts the same game type to
/// play the scene it is editing.
///
/// **Not the window helper this engine retired.** `WindowView` was plumbing *inside* an app, bundling
/// a window with the renderer an app drew through; the app it served was still the game. A shell is the
/// whole program around a game that has no window of its own — the part every game writes identically.
pub fn Shell(comptime desc: Desc) type {
    const Game = desc.game;
    comptime game.validate(Game);
    if (comptime !(desc.config.enableRendering() and desc.config.enablePresentation())) {
        @compileError("shell.Shell: a game draws to its window, so the config needs a GPU with rendering and presentation");
    }
    const RuntimeContext = application.RuntimeContext(desc.config);

    return struct {
        const Self = @This();

        pub const config = desc.config;

        runtime_ctx: RuntimeContext,
        window: engine.WindowSystem.WindowHandle,
        surface: engine.Gpu.SurfaceHandle,
        /// The game, fed every event the window gets: alone in its window, everything is its.
        hosted: game.Hosted(Game),

        pub fn onInit(ctx: *RuntimeContext) !Self {
            const window = try ctx.windowSystem().createWindow(desc.window);
            errdefer ctx.windowSystem().destroyWindow(window);
            const surface = try ctx.present().createSurfaceForWindow(window);
            errdefer ctx.present().destroySurface(surface);

            // Lent to the game for `init` only; it builds its live world and keeps nothing of this.
            var level = try scene.Scene(Game.Components).loadAsset(ctx.allocator, ctx.assets(), desc.scene);
            defer level.deinit();

            const hosted = try game.Hosted(Game).start(.{
                .allocator = ctx.allocator,
                .io = ctx.io,
                .gpu = ctx.gpu(),
                .assets = ctx.assets(),
            }, &level);
            return .{ .runtime_ctx = ctx.*, .window = window, .surface = surface, .hosted = hosted };
        }

        /// The game — whose renderer presents to the surface — before the surface, the surface before
        /// its window.
        pub fn onDeinit(self: *Self) void {
            self.hosted.stop();
            self.runtime_ctx.present().destroySurface(self.surface);
            self.runtime_ctx.windowSystem().destroyWindow(self.window);
        }

        pub fn onUpdate(self: *Self, time_step: std.Io.Duration) !void {
            // The size `onRender` will hand the game, in pixels: the surface is the window's framebuffer.
            const view_size = try self.runtime_ctx.windowSystem().framebufferSize(self.window);
            switch (try self.hosted.tick(time_step, view_size)) {
                .none => {},
                .quit => self.runtime_ctx.quit(),
            }
        }

        pub fn onEvent(self: *Self, event: engine.WindowSystem.Event) !void {
            self.hosted.feed(event);
            switch (event) {
                .window_quit => self.runtime_ctx.quit(),
                else => {},
            }
        }

        pub fn onRender(self: *Self, frame: engine.rendering.Frame) !void {
            try self.hosted.render(frame, .{ .surface = self.surface });
        }
    };
}

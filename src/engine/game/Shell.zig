const std = @import("std");
const core = @import("core");
const asset = @import("asset");
const game = @import("game.zig");
const scene = @import("../scene/scene.zig");

/// What a shell runs and how.
pub const Desc = struct {
    /// The game type: see `engine.game` for what it declares.
    game: type,
    /// The app's platform: a window system, and a GPU with rendering and presentation — a game draws,
    /// so a shell refuses a config without them.
    config: core.Config,
    window: core.WindowSystem.WindowSpec,
    /// The scene the game starts in, loaded from the built assets.
    scene: asset.SceneHandle,
};

/// The program that runs one game alone: an `Application` owning a window and its surface, which loads
/// the scene, hosts the game, feeds it the runtime's input and the window's size, renders it to the
/// surface, and quits when the window closes or the game asks to.
///
/// **A provided default, not a requirement.** It is an ordinary `Application` written against the
/// game's public interface, so a project wanting more — a settings screen before the game, fullscreen,
/// a second window — writes its own the same way. The editor is one: it hosts the same game type to
/// play the scene it is editing.
///
/// **Not the window helper this engine retired.** `WindowView` was plumbing *inside* an app, bundling
/// a window with the renderer an app drew through; the app it served was still the game. A shell is the
/// whole program around a game that has no window of its own — the part every game writes identically,
/// including the resize forwarding that silently fails on Wayland when forgotten.
///
/// Names `RuntimeContext`, which the game interface deliberately does not (`Services` is plain fields):
/// if root `CLAUDE.md` priority 4 moves that type into `runtime`, this moves with it.
pub fn Shell(comptime desc: Desc) type {
    const Game = desc.game;
    comptime game.validate(Game);
    if (comptime !(desc.config.enableRendering() and desc.config.enablePresentation())) {
        @compileError("engine.game.Shell: a game draws to its window, so the config needs a GPU with rendering and presentation");
    }
    const RuntimeContext = core.RuntimeContext(desc.config);

    return struct {
        const Self = @This();

        pub const config = desc.config;

        runtime_ctx: RuntimeContext,
        window: core.WindowSystem.WindowHandle,
        surface: core.Gpu.SurfaceHandle,
        game: Game,

        pub fn onInit(ctx: *RuntimeContext) !Self {
            const window = try ctx.windowSystem().createWindow(desc.window);
            errdefer ctx.windowSystem().destroyWindow(window);
            const surface = try ctx.present().createSurfaceForWindow(window);
            errdefer ctx.present().destroySurface(surface);

            // Lent to the game for `init` only; it builds its live world and keeps nothing of this.
            var level = try scene.Scene(Game.Components).loadAsset(ctx.allocator, ctx.assets(), desc.scene);
            defer level.deinit();

            const hosted = try Game.init(.{
                .allocator = ctx.allocator,
                .io = ctx.io,
                .gpu = ctx.gpu(),
                .assets = ctx.assets(),
            }, &level);
            return .{ .runtime_ctx = ctx.*, .window = window, .surface = surface, .game = hosted };
        }

        /// The game — whose renderer presents to the surface — before the surface, the surface before
        /// its window.
        pub fn onDeinit(self: *Self) void {
            self.game.deinit();
            self.runtime_ctx.present().destroySurface(self.surface);
            self.runtime_ctx.windowSystem().destroyWindow(self.window);
        }

        pub fn onUpdate(self: *Self, time_step: std.Io.Duration) !void {
            // The size `onRender` will hand the game, in pixels: the surface is the window's framebuffer.
            const view_size = try self.runtime_ctx.windowSystem().framebufferSize(self.window);
            switch (try self.game.update(self.runtime_ctx.input(), time_step, view_size)) {
                .none => {},
                .quit => self.runtime_ctx.quit(),
            }
        }

        pub fn onEvent(self: *Self, event: core.WindowSystem.Event) !void {
            switch (event) {
                // The surface's half of a resize; the game's renderer follows its output by itself. Only
                // Wayland's swapchain cannot learn the new size on its own, which is why it is easy to
                // forget — and why it is here rather than in every game.
                .window_resized => |resized| if (resized.window.eql(self.window)) try self.runtime_ctx.gpu().resizeSurface(self.surface, resized.size),
                .window_quit => self.runtime_ctx.quit(),
                else => {},
            }
        }

        pub fn onRender(self: *Self, frame: core.rendering.Frame) !void {
            try self.game.render(frame, .{ .surface = self.surface });
        }
    };
}

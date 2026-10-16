//! The default program around an applet: `Shell(desc)` runs one applet alone in a window.
//!
//! A module of its own because it is the one piece that needs both sides: the engine's applet interface
//! (`egg-9`) and the runtime's application contract (`application`). In the engine, the engine would
//! name the runtime's contract; in `application`, the runtime would depend on the engine. Above both,
//! neither does. See `CLAUDE.md` beside this file.

const std = @import("std");
const engine = @import("egg-9");
const application = @import("application");

const applet = engine.applet;
const scene = engine.scene;

/// What a shell runs and how.
pub const Desc = struct {
    /// The applet type: see `engine.applet` for what it declares.
    applet: type,
    /// The app's platform: a window system, and a GPU with rendering and presentation — an applet draws,
    /// so a shell refuses a config without them.
    config: application.Config,
    window: engine.WindowSystem.WindowSpec,
    /// The scene the applet starts in, loaded from the built assets.
    scene: engine.asset.SceneHandle,
};

/// The program that runs one applet alone: an `Application` owning a window and its surface, which loads
/// the scene, hosts the applet (`Hosted`), feeds it every event its window gets and the window's size,
/// renders it to the surface, and quits when the window closes or the applet asks to.
///
/// **A provided default, not a requirement.** It is an ordinary `Application` written against the
/// applet's public interface, so a project wanting more — a settings screen before the applet, fullscreen,
/// a second window — writes its own the same way. The editor is one: it hosts the same applet type to
/// play the scene it is editing.
///
/// **Not the window helper this engine retired.** `WindowView` was plumbing *inside* an app, bundling
/// a window with the renderer an app drew through; the app it served was still the applet. A shell is the
/// whole program around an applet that has no window of its own — the part every applet writes identically.
pub fn Shell(comptime desc: Desc) type {
    const Applet = desc.applet;
    comptime applet.validate(Applet);
    if (comptime !(desc.config.enableRendering() and desc.config.enablePresentation())) {
        @compileError("shell.Shell: an applet draws to its window, so the config needs a GPU with rendering and presentation");
    }
    const RuntimeContext = application.RuntimeContext(desc.config);

    return struct {
        const Self = @This();

        pub const config = desc.config;

        runtime_ctx: RuntimeContext,
        window: engine.WindowSystem.WindowHandle,
        surface: engine.Gpu.SurfaceHandle,
        /// The applet, fed every event the window gets: alone in its window, everything is its.
        hosted: applet.Hosted(Applet),

        pub fn onInit(self: *Self, ctx: *RuntimeContext) !void {
            const window = try ctx.windowSystem().createWindow(desc.window);
            errdefer ctx.windowSystem().destroyWindow(window);
            const surface = try ctx.present().createSurfaceForWindow(window);
            errdefer ctx.present().destroySurface(surface);

            // Lent to the applet for `init` only; it builds its live world and keeps nothing of this.
            var level = try scene.Scene(Applet.Components).loadAsset(ctx.allocator, ctx.assets(), desc.scene);
            defer level.deinit();

            self.* = .{ .runtime_ctx = ctx.*, .window = window, .surface = surface, .hosted = undefined };
            try self.hosted.start(.{
                .allocator = ctx.allocator,
                .io = ctx.io,
                .gpu = ctx.gpu(),
                .assets = ctx.assets(),
            }, &level);
        }

        /// The applet — whose renderer presents to the surface — before the surface, the surface before
        /// its window.
        pub fn onDeinit(self: *Self) void {
            self.hosted.stop();
            self.runtime_ctx.present().destroySurface(self.surface);
            self.runtime_ctx.windowSystem().destroyWindow(self.window);
        }

        pub fn onUpdate(self: *Self, time_step: std.Io.Duration) !void {
            // The size `onRender` will hand the applet, in pixels: the surface is the window's framebuffer.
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

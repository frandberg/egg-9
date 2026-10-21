//! Playing the scene being edited with the game's own logic: the game, an app, hosted as the runtime
//! hosts one (`application.Hosted`) — held still or stepped while paused, started or stopped between
//! frames, and handed the editor's versions of what it declared.
//!
//! **What the game is handed is the editor's.** Its `Context` is the editor's memory, I/O and device;
//! its assets are the editor's, with the maps being painted and the scene being edited served as they
//! are (`ServedScene`, over `TileEdits`); its canvases are viewports of the editor's UI, the first in the
//! scene view's, the rest in panels of their own while it plays (`imgui.Viewport.asCanvas`).
//!
//! **Pause and step are the editor's.** Holding an app still is a host's decision that only this host
//! makes — the runtime never pauses. What every host shares stays in `Hosted`: the input fold and the
//! rule for clearing its edges, which `Hosted.idle` applies while the game is held. A step is one
//! `tick` while paused.
//!
//! Generic over the game, so its tests can host a fake one: a real game makes a renderer, which needs
//! a device.

const std = @import("std");
const engine = @import("egg-9");
const application = @import("application");
const imgui = @import("imgui_integration");
const ServedScene = @import("ServedScene.zig");

const ig = imgui.ig;
const log = std.log.scoped(.editor);

/// The first size of a panel showing one of the game's canvases. The editor's own: what the game's
/// canvases become under the runtime — a window's title and size — is its program's (`Desc.windows`),
/// which the editor never sees. ImGui remembers the size after that.
const panel_size: ig.Vec2 = .{ .x = 640, .y = 360 };

/// `Game` played by a host that declares `host` — the editor's own declaration — which must declare
/// at least what the game does: the device, and a canvas for the clipboard to come with.
pub fn PlaySession(comptime Game: type, comptime host: application.Declaration) type {
    const declaration = application.declarationOf(Game);
    const CanvasName = application.CanvasName(declaration);
    const names = comptime std.enums.values(CanvasName);
    const has_canvases = declaration.canvases.len > 0;
    if (declaration.gpu and !host.gpu) @compileError("the game declares the device, which its host does not have");
    if (has_canvases and host.canvases.len == 0) @compileError("the game declares canvases, and its host has no clipboard to lend them");

    return struct {
        const Self = @This();

        pub const Hosted = application.Hosted(Game);
        pub const Scene = engine.scene.Scene;
        /// What its host is handed, and lends the game from.
        pub const HostContext = application.Context(host);

        /// A game being played and everything it was lent, which come and go together.
        pub const Playing = struct {
            hosted: Hosted,
            /// The scene being edited, as the game's assets serve it.
            served: ServedScene,
            /// The scene view's viewport, where the first canvas is shown.
            primary: ?*imgui.Viewport,
            /// Every canvas after the first, each in a panel of its own.
            extra: std.enums.EnumArray(CanvasName, ?imgui.Viewport) = .initFill(null),
        };

        /// The game and what it was lent, while the scene is playing; `null` while editing.
        current: ?Playing = null,
        /// Not updating: each tick idles the game instead, clearing its input's edges all the same.
        paused: bool = false,
        /// While paused, update once at the next tick.
        stepping: bool = false,
        /// Start or stop, asked for by the UI or a failed frame and applied by the editor at the top of
        /// its next `onUpdate`.
        ///
        /// **Never applied where it is asked for.** The UI is built in `onRender`, while this frame is
        /// being recorded and before it is submitted, and stopping destroys the game's renderer:
        /// `destroy*` waits only for work already submitted, so this frame would run against destroyed
        /// pipelines. `onUpdate` is between frames — the last submitted, the next not begun.
        pending: ?enum { play, stop } = null,

        pub fn playing(self: *const Self) bool {
            return self.current != null;
        }

        /// The game being played, or `null`.
        pub fn hosted(self: *Self) ?*Hosted {
            const current = if (self.current) |*current| current else return null;
            return &current.hosted;
        }

        /// Start the game, lent the host's own memory, I/O, device and clipboard (`ctx`) and `assets` —
        /// the maps being painted as painted — with the edited scene served as `scene`: its save, unsaved
        /// edits included. A scene that cannot be saved is refused with the error and `diagnostics`
        /// saying where. `scene` is the edited scene's handle in the registry, or `null` when it has
        /// none, and then the game loads only what was built. Its first canvas is shown in `primary`, the
        /// rest in viewports of `format`, the UI's (`Gui.canvasFormat`).
        pub fn start(
            self: *Self,
            ctx: HostContext,
            assets: engine.Assets,
            primary: ?*imgui.Viewport,
            format: engine.Gpu.Format.Color,
            authored: *const Scene,
            scene: ?engine.asset.SceneHandle,
            diagnostics: *engine.entities.Diagnostics,
        ) !void {
            std.debug.assert(self.current == null);
            var out: std.Io.Writer.Allocating = .init(ctx.allocator);
            defer out.deinit();
            try authored.save(&out.writer, diagnostics);

            self.current = .{ .hosted = .{ .app = undefined }, .served = .init(ctx.allocator, assets, scene, try out.toOwnedSlice()), .primary = primary };
            const current = &self.current.?;
            errdefer {
                current.served.deinit();
                self.current = null;
            }

            var canvases: std.enums.EnumArray(CanvasName, engine.WindowSystem.Canvas) = .initUndefined();
            if (comptime has_canvases) {
                canvases.set(names[0], primary.?.asCanvas());
                for (names[1..]) |name| {
                    current.extra.set(name, imgui.Viewport.init(ctx.gpu(), format));
                    canvases.set(name, current.extra.getPtr(name).*.?.asCanvas());
                }
            }
            errdefer releaseCanvases(current);

            try current.hosted.start(.init(.{
                .allocator = ctx.allocator,
                .io = ctx.io,
                .assets = current.served.assets(),
                .environ = ctx.environ,
                .device = if (comptime declaration.gpu) ctx.gpu() else null,
                .system_clipboard = if (comptime has_canvases) ctx.clipboard() else null,
                .canvases = canvases,
            }));
            self.paused = false;
            self.stepping = false;
        }

        /// Drop the game and everything it built. Ownership is explicit, so there is nothing to reset by
        /// hand: the authored scene was never the game's, and the assets it loaded are counted, so the
        /// editor's own outlive it. Its canvases go after it, since it drew into them.
        pub fn stop(self: *Self) void {
            const current = if (self.current) |*current| current else return;
            current.hosted.stop();
            releaseCanvases(current);
            current.served.deinit();
            self.current = null;
            self.paused = false;
            self.stepping = false;
        }

        fn releaseCanvases(current: *Playing) void {
            if (comptime !has_canvases) return;
            for (names) |name| if (current.extra.getPtr(name).*) |*shown| {
                shown.deinit();
                current.extra.set(name, null);
            };
            if (current.primary) |primary| primary.releaseCursor();
        }

        /// The viewport showing `name`.
        fn viewport(current: *Playing, name: CanvasName) *imgui.Viewport {
            if (name == names[0]) return current.primary.?;
            return &current.extra.getPtr(name).*.?;
        }

        /// An event from the editor's window, passed to the game if it is the game's: about the canvas
        /// under the pointer — or the focused one, or the first — with its cursor in that canvas's view.
        /// Routed by `engine.InputState.forwards` as to a consumer with the keyboard while one of its
        /// viewports is focused and the pointer while that one is hovered, so keys typed into the
        /// inspector never reach it and a key released over a panel still comes up. The editor's own
        /// window events — its closing, its resizes, its display — are not the game's.
        pub fn route(self: *Self, event: engine.WindowSystem.Event) void {
            if (comptime !has_canvases) return;
            const current = if (self.current) |*current| current else return;
            switch (event) {
                .window_quit, .window_resized, .window_content_scale_changed => return,
                else => {},
            }
            var under: ?*imgui.Viewport = null;
            var focused: ?*imgui.Viewport = null;
            for (names) |name| {
                const shown = viewport(current, name);
                if (shown.hovered and under == null) under = shown;
                if (shown.focused and focused == null) focused = shown;
            }
            const target = under orelse focused orelse viewport(current, names[0]);
            if (!engine.InputState.forwards(event, focused != null, target.hovered)) return;
            current.hosted.feed(target.mapEvent(event)) catch |err| log.err("game event failed: {t}", .{err});
        }

        /// The panels' viewports follow their windows' sizes. **Between frames only** (`Viewport.applyResize`);
        /// the first canvas's viewport is the scene view's, which resizes its own.
        pub fn applyResizes(self: *Self) void {
            const current = if (self.current) |*current| current else return;
            for (names) |name| if (current.extra.getPtr(name).*) |*shown| {
                shown.applyResize() catch |err| log.err("canvas {t}: {t}", .{ name, err });
            };
        }

        /// The panels showing every canvas after the first, while playing, each first opened at
        /// `panel_size`.
        pub fn showPanels(self: *Self, gui: *imgui.Gui) void {
            const current = if (self.current) |*current| current else return;
            // Inline: each panel's title is its canvas's name, known at compile time.
            inline for (names) |name| if (current.extra.getPtr(name).*) |*shown| {
                ig.setNextWindowSize(panel_size, .first_use_ever);
                ig.pushStyleVarImVec2(.window_padding, .{ .x = 0, .y = 0 });
                const open = ig.begin(comptime "Game: " ++ @tagName(name), null, imgui.Viewport.window_flags);
                ig.popStyleVar();
                if (open) shown.show(gui);
                ig.end();
            };
        }

        /// One fixed step: the game updates, unless paused and not stepping — then it idles.
        pub fn tick(self: *Self, time_step: std.Io.Duration) !application.Request {
            const hosted_game = self.hosted() orelse return .none;
            if (self.paused and !self.stepping) {
                hosted_game.idle();
                return .none;
            }
            self.stepping = false;
            return hosted_game.tick(time_step);
        }

        /// The game's frame, once every canvas it declared has a target to draw into.
        pub fn render(self: *Self, frame: engine.rendering.Frame) !void {
            const current = if (self.current) |*current| current else return;
            for (names) |name| if (viewport(current, name).target == null) return;
            try current.hosted.render(frame);
        }

        pub fn togglePause(self: *Self) void {
            if (self.current == null) return;
            self.paused = !self.paused;
            self.stepping = false;
        }

        /// Update once more while paused; nothing while running.
        pub fn step(self: *Self) void {
            if (self.paused) self.stepping = true;
        }
    };
}

/// A fake game counting its updates — the subject is the session's control flow, so faking the game
/// is harmless here, as for `application.check`. It declares no canvases and takes no device.
const Counter = struct {
    pub const declaration: application.Declaration = .{ .canvases = &.{}, .gpu = false, .time_step = application.hertz(60), .on_close = .quit, .reload_assets = false };
    updates: u32 = 0,
    pub fn onInit(self: *Counter, _: application.Context(declaration)) !void {
        self.* = .{};
    }
    pub fn onDeinit(_: *Counter) void {}
    pub fn onUpdate(self: *Counter, _: engine.Input, _: std.Io.Duration) !application.Request {
        self.updates += 1;
        return .none;
    }
};

/// The host a test plays `Counter` from: headless, as `Counter` is, so it lends no device and no
/// clipboard.
const test_host: application.Declaration = .{ .canvases = &.{}, .gpu = false, .time_step = application.hertz(60), .on_close = .quit, .reload_assets = false };
const TestSession = PlaySession(Counter, test_host);

fn testHostContext() TestSession.HostContext {
    return .init(.{
        .allocator = std.testing.allocator,
        .io = undefined,
        .assets = undefined,
        .environ = undefined,
        .device = null,
        .system_clipboard = null,
        .canvases = .initUndefined(),
    });
}

const step_time: std.Io.Duration = .fromNanoseconds(16_666_667);

test "paused, the game does not update; a step updates it exactly once" {
    var authored = TestSession.Scene.init(std.testing.allocator);
    defer authored.deinit();
    var session: TestSession = .{};
    var diagnostics: engine.entities.Diagnostics = .{};
    try session.start(testHostContext(), undefined, null, .r8g8b8a8_srgb, &authored, null, &diagnostics);
    defer session.stop();

    _ = try session.tick(step_time);
    session.togglePause();
    _ = try session.tick(step_time);
    _ = try session.tick(step_time);
    try std.testing.expectEqual(@as(u32, 1), session.hosted().?.app.updates);
    session.step();
    _ = try session.tick(step_time);
    _ = try session.tick(step_time);
    try std.testing.expectEqual(@as(u32, 2), session.hosted().?.app.updates);
}

test "a scene that cannot be saved does not play, and says where" {
    var authored = TestSession.Scene.init(std.testing.allocator);
    defer authored.deinit();
    var prng = std.Random.DefaultPrng.init(1);
    _ = try authored.create(prng.random(), .{ .tag = try .fromText("\xff") });

    var session: TestSession = .{};
    var diagnostics: engine.entities.Diagnostics = .{};
    try std.testing.expectError(error.InvalidUtf8, session.start(testHostContext(), undefined, null, .r8g8b8a8_srgb, &authored, null, &diagnostics));
    try std.testing.expect(!session.playing());
    try std.testing.expectEqualStrings("components.tag", diagnostics.path);
}

//! Playing the scene inside the editor: starting the game on a copy of the scene, stopping it, pausing and
//! stepping it, and mapping the cursor into its view. See "Play runs the game" in `editor/CLAUDE.md`.

const std = @import("std");
const builtin = @import("builtin");
const engine = @import("egg-9");
const imgui = @import("imgui_integration");
const game = @import("game");
const options = @import("editor_options");
const Application = @import("Application.zig");
const Viewport = @import("Viewport.zig");
const theme = @import("theme.zig");
const layout = @import("layout.zig");
const program_log = @import("log.zig");
const clipboard = @import("clipboard.zig");
const Catalog = @import("Catalog.zig");
const Widgets = @import("widgets.zig").Widgets;
const handles = @import("handles.zig");
const payload = @import("payload.zig");
const TileEdits = @import("TileEdits.zig");
const grid = @import("grid.zig");
const playing = @import("play.zig");
const scene_view = @import("scene_view.zig");
const tiles = @import("tiles.zig");
const menus = @import("menus.zig");
const document = @import("document.zig");
const hierarchy_panel = @import("panels/hierarchy.zig");
const inspector_panel = @import("panels/inspector.zig");
const log_panel = @import("panels/log.zig");

const ig = imgui.ig;
const math = engine.math;
const log = std.log.scoped(.editor);

const Game = Application.Game;
const Hosted = Application.Hosted;
const Components = Application.Components;
const Scene = Application.Scene;
const Entity = Application.Entity;
const EntityUuid = Application.EntityUuid;
const Drawing = Application.Drawing;
const transform_component = Application.transform_component;
const sprite_component = Application.sprite_component;
const body_component = Application.body_component;
const name_component = Application.name_component;
const tilemap_component = Application.tilemap_component;
const rotate_snap = Application.rotate_snap;
const scale_snap = Application.scale_snap;

/// Start playing a copy of the scene as it is now, unsaved edits included.
pub fn startPlay(self: *Application) void {
    var copy = playableScene(self) catch return;
    defer copy.deinit();
    const services: engine.game.Services = .{
        .allocator = self.runtime_ctx.allocator,
        .io = self.runtime_ctx.io,
        .gpu = self.runtime_ctx.gpu(),
        .assets = self.runtime_ctx.assets(),
    };
    self.play = .{ .game = undefined };
    self.play.?.start(services, &copy) catch |err| {
        self.play = null;
        self.setStatus("cannot play: {t}", .{err});
        return;
    };
    self.setStatus("playing", .{});
}

/// What the game is handed: `Scene.canonicalCopy`, the scene as a standalone run would load it after a
/// save. A scene that cannot be saved cannot be played either, and says why.
pub fn playableScene(self: *Application) !Scene {
    var diagnostics: engine.scene.Diagnostics = .{};
    return self.scene.canonicalCopy(&diagnostics) catch |err| {
        self.setStatus("cannot play: {t} {f}", .{ err, diagnostics });
        return err;
    };
}

/// Drop the game and everything it built. Ownership is explicit, so there is nothing to reset by hand:
/// the authored scene was never the game's, and the assets it loaded are counted, so the editor's
/// atlases and tilemaps outlive it.
pub fn stopPlay(self: *Application, comptime format: []const u8, args: anytype) void {
    const play = if (self.play) |*play| play else return;
    play.stop();
    self.play = null;
    self.setStatus(format, args);
}

pub fn togglePlay(self: *Application) void {
    self.pending = if (self.play == null) .play else .stop;
}

pub fn togglePause(self: *Application) void {
    const play = if (self.play) |*play| play else return;
    play.togglePause();
}

pub fn stepOnce(self: *Application) void {
    const play = if (self.play) |*play| play else return;
    play.step();
}

/// An event as the game in the viewport sees it: a cursor position from its view's top-left, in screen
/// coordinates (`Input`'s units), through the image wherever the window is.
pub fn forGame(self: *const Application, event: engine.WindowSystem.Event) engine.WindowSystem.Event {
    var mapped = event;
    switch (mapped) {
        .cursor_moved => |*moved| {
            const pixel = self.viewport.pixelAt(moved.position);
            const scale = ig.getIO().?.display_framebuffer_scale;
            moved.position = .{ .x = pixel.x / scale.x, .y = pixel.y / scale.y };
        },
        else => {},
    }
    return mapped;
}

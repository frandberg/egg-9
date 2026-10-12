//! Playing the scene inside the editor, as the application sees it: starting and stopping the session
//! (`PlaySession.zig`) with the status bar told, and mapping the cursor into the game's view. See "Play runs the game" in `editor/CLAUDE.md`.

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

/// Start the game on the scene as it is now, unsaved edits included (`PlaySession.start`).
pub fn startPlay(self: *Application) void {
    const services: engine.game.Services = .{
        .allocator = self.runtime_ctx.allocator,
        .io = self.runtime_ctx.io,
        .gpu = self.runtime_ctx.gpu(),
        // The runtime's, with the maps being painted served as painted: Play runs the cells on screen.
        .assets = self.tile_edits.assets(),
    };
    var diagnostics: engine.scene.Diagnostics = .{};
    self.play.start(services, &self.scene, &diagnostics) catch |err| {
        self.setStatus("cannot play: {t} {f}", .{ err, diagnostics });
        return;
    };
    self.setStatus("playing", .{});
}

pub fn stopPlay(self: *Application, comptime format: []const u8, args: anytype) void {
    if (!self.play.playing()) return;
    self.play.stop();
    self.setStatus(format, args);
}

pub fn togglePlay(self: *Application) void {
    self.play.pending = if (self.play.playing()) .stop else .play;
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

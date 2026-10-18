//! The editor: its parts, and the four callbacks the runtime drives (`onInit`, `onUpdate`, `onEvent`,
//! `onRender`). Each part owns its state and takes what it reads of the others on each call:
//!
//! - `Document` — the scene, the selection, the history and the tilemaps being painted, and what
//!   changes them as a whole: the clipboard, undo and redo, save, revert, a brush stroke;
//! - `SceneView` — the viewport window and the scene seen through it: drawing, overlays, grid, gizmo,
//!   camera, picking, the brush;
//! - `PlaySession` — the game playing the scene, paused or stepped;
//! - `panels/` — the Hierarchy, Inspector and Log panels;
//! - `menus.zig` — the menu, the toolbar, the status bar, the shortcuts and the confirm dialog: the one
//!   part that reaches every other, so the one that takes the application.
//!
//! What stays here is what they share — the window and the UI, the registry's catalog, the editor's
//! asset references, the status line — and the composition.

const std = @import("std");
const engine = @import("egg-9");
const application = @import("application");
const imgui = @import("imgui_integration");
const options = @import("editor_options");
const components = @import("components.zig");
const Document = @import("document/Document.zig");
const SceneView = @import("scene_view/SceneView.zig");
const PlaySession = @import("play/PlaySession.zig").PlaySession;
const Status = @import("Status.zig");
const Catalog = @import("Catalog.zig");
const AssetBrowser = @import("panels/AssetBrowser.zig").AssetBrowser;
const theme = @import("theme.zig");
const layout = @import("layout.zig");
const menus = @import("menus.zig");
const hierarchy = @import("panels/hierarchy.zig");
const Inspector = @import("panels/Inspector.zig");
const Log = @import("panels/Log.zig");

const ig = imgui.ig;
const log = std.log.scoped(.editor);

const Application = @This();

pub const config = application.Config{
    .window_system = .{ .glfw = .{} },
    .gpu = .{ .rendering = true, .presentation = true },
};

pub const RuntimeContext = application.RuntimeContext(config);

runtime_ctx: RuntimeContext,
/// The window and its surface, which only the UI draws to: the scene is in the viewport.
window: engine.WindowSystem.WindowHandle,
surface: engine.Gpu.SurfaceHandle,
gui: *imgui.Gui,
/// Where ImGui keeps the window layout between runs — the user's settings directory, versioned by
/// `layout.version` — or `null` when there is no such directory, and the layout is not remembered.
ini_path: ?[:0]u8,
/// "Reset layout" was chosen: rebuild the default before the dockspace is next submitted.
reset_layout: bool = false,
/// Frames until the Assets window is focused, bringing its tab in front of the Log's: set when the
/// default layout is built, acted on the frame after, once both windows are in their dock node.
front_assets: u2 = 0,
/// An action that would lose unsaved edits, waiting on the user's answer.
confirm: ?enum { quit, revert } = null,
/// The last update's step, for ImGui's frame timing and the camera's controls.
dt: f32 = 1.0 / 60.0,
show_demo: bool = false,
status: Status = .{},
/// The game's atlases and tilemaps by name, from its registry: what the pickers and the Assets panel
/// offer, and where each tilemap's source is.
catalog: Catalog,
/// The editor's own references to what it draws — atlases and tilemaps — never whether something is
/// loaded: a map a hosted game loaded is gone when the game unloads it (`engine.AssetSet`). Loaded
/// through `document.tile_edits.assets()`, so a map being painted is drawn as painted.
owned: engine.AssetSet,
asset_browser: AssetBrowser = .{},
document: Document,
view: SceneView,
/// The game playing the scene, while it is. Its input is its own: the runtime's events routed to it
/// as to a consumer with the keyboard while the viewport window is focused and the pointer while its
/// image is hovered (`engine.InputState.forwards`), with the cursor mapped into its view, so keys
/// typed into the inspector never reach it.
play: PlaySession(components.Game) = .{},
inspector: Inspector = .{},
log_panel: Log = .{},

pub fn onInit(self: *Application, ctx: *RuntimeContext) !void {
    const window = try ctx.windowSystem().createWindow(.{ .size = .{ .width = 1280, .height = 800 }, .title = options.editor_name });
    errdefer ctx.windowSystem().destroyWindow(window);
    const surface = try ctx.present().createSurfaceForWindow(window);
    errdefer ctx.present().destroySurface(surface);

    const ini_path = layoutFile(ctx);
    errdefer if (ini_path) |path| ctx.allocator.free(path);

    const clipboard: engine.WindowSystem.Clipboard = .{ .window_system = ctx.windowSystem(), .window = window };
    // The only thing drawing to the surface, so it clears it; the scene is an image in a window.
    const gui = try imgui.Gui.create(ctx.allocator, .{
        .output = ctx.present().output(window),
        .clipboard = clipboard,
        .gpu = ctx.gpu(),
        .ini_path = ini_path,
        .clear_color = .{ .float = theme.background },
        .style = &theme.apply,
        .font = .{ .ttf = @embedFile("inter_ttf"), .size = theme.font_size },
        // The editor's own images — the viewport's, drawn 1:1, and sprite thumbnails — kept hard-edged:
        // a thumbnail shrinks or grows art of any kind, and blurring pixel art there hides what it is.
        .image_filter = .nearest,
    });
    errdefer gui.destroy();
    // Dragging inside the viewport is the scene's — a pan, a box select — not a move of its window.
    ig.getIO().?.config_windows_move_from_title_bar_only = true;
    const format = gui.outputFormat();

    var catalog = Catalog.read(ctx.allocator, ctx.io);
    errdefer catalog.deinit();

    self.* = .{
        .runtime_ctx = ctx.*,
        .window = window,
        .surface = surface,
        .gui = gui,
        .ini_path = ini_path,
        .catalog = catalog,
        .owned = undefined,
        .document = undefined,
        .view = undefined,
    };
    // The parts point into `self` — the catalog, the status line, the tile edits — which is where it
    // lives (`application`'s in-place init).
    try self.document.init(ctx.allocator, ctx.io, clipboard, ctx.assets(), &self.catalog, &self.status);
    errdefer self.document.deinit();
    try self.view.init(ctx.allocator, ctx.gpu(), format, &self.document.tile_edits, &self.status);
    errdefer self.view.deinit();
    // Through the tile edits, as the game it plays will be: the maps being painted are served as
    // painted.
    self.owned = .init(ctx.allocator, self.document.tile_edits.assets());
    self.status.set("opened {s}", .{options.scene_path});
}

pub fn onDeinit(self: *Application) void {
    // The game first: it renders into the viewport's target.
    self.play.stop();
    self.view.deinit();
    // The references before the edits they are served through.
    self.owned.deinit();
    self.document.deinit();
    self.catalog.deinit();
    // ImGui writes the layout file as it goes, so the path outlives the context.
    self.gui.destroy();
    if (self.ini_path) |path| self.runtime_ctx.allocator.free(path);
    self.runtime_ctx.present().destroySurface(self.surface);
    self.runtime_ctx.windowSystem().destroyWindow(self.window);
}

pub fn onUpdate(self: *Application, time_step: std.Io.Duration) !void {
    self.dt = engine.utils.time.seconds(time_step);
    // Here, between frames, because recreating the target waits for the device: see `applyResize`.
    self.view.viewport.applyResize() catch |err| log.err("viewport: {t}", .{err});
    if (self.play.pending) |transition| {
        self.play.pending = null;
        switch (transition) {
            .play => self.startPlay(),
            .stop => self.stopPlay("stopped", .{}),
        }
    }

    if (self.play.playing()) {
        const request = self.play.tick(time_step, self.view.viewport.size) catch |err| {
            log.err("game update failed: {t}", .{err});
            self.stopPlay("stopped: the game's update failed ({t})", .{err});
            return;
        };
        if (request == .quit) self.stopPlay("stopped by the game", .{});
    }
}

pub fn onEvent(self: *Application, event: engine.WindowSystem.Event) !void {
    self.gui.handleEvent(event);
    if (self.play.playing()) {
        // Not `Gui.captures`: with the scene in a window of the UI, ImGui wants the keyboard whenever that
        // window is focused, and would keep every key from the game. The game has the keyboard while the
        // viewport is focused and the pointer while its image is hovered — last frame's, since events
        // arrive before this frame's UI is built.
        if (engine.InputState.forwards(event, self.view.viewport.focused, self.view.viewport.hovered)) {
            self.play.feed(self.view.gameEvent(event));
        }
    }
    switch (event) {
        // Not at once with unsaved edits: the window-system close is only a request, and the editor
        // answers it once the user has (`menus.confirmDialog`).
        .window_quit => if (self.document.history.dirty()) {
            self.confirm = .quit;
        } else self.runtime_ctx.quit(),
        else => {},
    }
}

pub fn onRender(self: *Application, frame: engine.rendering.Frame) !void {
    try self.gui.newFrame(self.dt);
    imgui.gizmo.beginFrame();
    // Every edit this frame — and on until no widget is held — is one session of the history.
    try self.document.history.begin(&self.document.scene);
    try menus.menuBar(self);
    // The bars before the dockspace, which fills what they leave of the window.
    menus.toolbar(self);
    menus.statusBar(self);
    const main_viewport = ig.getMainViewport().?;
    const dockspace = layout.dockspaceId();
    if (self.reset_layout) {
        layout.build(dockspace, main_viewport.work_size);
        self.reset_layout = false;
        self.front_assets = 2;
    } else if (layout.ensure(dockspace, main_viewport.work_size)) self.front_assets = 2;
    _ = ig.dockSpaceOverViewportEx(dockspace, main_viewport, .{}, null);

    // Starting play hands the game the keyboard: it reads keys while the viewport window is focused
    // (`InputState.forwards`), and choosing Play from the menu leaves the focus on whatever had it.
    if (self.play.pending) |transition| if (transition == .play) ig.setWindowFocusStr(layout.viewport);
    try hierarchy.show(&self.document);
    self.inspector.show(self.gui, &self.document, &self.view, &self.catalog, &self.owned);
    self.log_panel.show(self.runtime_ctx.io);
    if (self.front_assets > 0) {
        self.front_assets -= 1;
        if (self.front_assets == 0) ig.setNextWindowFocus();
    }
    self.asset_browser.show(&self.catalog, &self.owned, self.gui);
    try menus.confirmDialog(self);
    if (self.show_demo) ig.showDemoWindow(&self.show_demo);
    try self.view.window(self.gui, &self.document, &self.owned, &self.catalog, self.dt, self.play.playing());

    // A gesture ends when nothing is held — no widget, no handle: a drag is one step back, not one per
    // frame. ImGuizmo is not an ImGui item, so its drag is asked about separately.
    if (!ig.isAnyItemActive() and !imgui.gizmo.isUsing()) try self.document.history.commit(&self.document.scene);

    if (self.play.playing()) {
        // The game draws itself, through its own camera, into the viewport. The authored scene and its
        // overlays wait until play stops.
        if (self.view.viewport.output()) |output| self.play.render(frame, output) catch |err| {
            log.err("game render failed: {t}", .{err});
            self.status.set("stopping: the game's render failed ({t})", .{err});
            self.play.pending = .stop;
        };
    } else try self.view.render(frame);
    try self.gui.render(frame);
}

/// Start the game on the scene as it is now, unsaved edits included (`PlaySession.start`), with the
/// maps being painted served as painted.
fn startPlay(self: *Application) void {
    const services: engine.game.Services = .{
        .allocator = self.runtime_ctx.allocator,
        .io = self.runtime_ctx.io,
        .gpu = self.runtime_ctx.gpu(),
        .assets = self.document.tile_edits.assets(),
    };
    var diagnostics: engine.scene.Diagnostics = .{};
    self.play.start(services, &self.document.scene, &diagnostics) catch |err| {
        self.status.set("cannot play: {t} {f}", .{ err, diagnostics });
        return;
    };
    self.status.set("playing", .{});
}

fn stopPlay(self: *Application, comptime format: []const u8, args: anytype) void {
    if (!self.play.playing()) return;
    self.play.stop();
    self.status.set(format, args);
}

/// Play or stop, at the next `onUpdate` (`PlaySession.pending`).
pub fn togglePlay(self: *Application) void {
    self.play.pending = if (self.play.playing()) .stop else .play;
}

/// The window layout's settings file (`layout.settingsFile`), in the editor's settings directory, which
/// is made if it is missing. `null` — with a warning — when there is none: the editor then works with
/// the default layout every run rather than writing somewhere arbitrary, like its working directory.
fn layoutFile(ctx: *RuntimeContext) ?[:0]u8 {
    // The editor's own, per game: one shared by every game's editor mixed their layouts.
    const dir = ctx.userConfigDir(ctx.allocator, options.editor_name) catch |err| {
        log.warn("no settings directory ({t}); the window layout will not be remembered", .{err});
        return null;
    };
    defer ctx.allocator.free(dir);
    std.Io.Dir.cwd().createDirPath(ctx.io, dir) catch |err| {
        log.warn("cannot create {s} ({t}); the window layout will not be remembered", .{ dir, err });
        return null;
    };
    return layout.settingsFile(ctx.allocator, dir);
}

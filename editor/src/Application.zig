//! The editor: its state, and the four callbacks the runtime drives (`onInit`, `onUpdate`, `onEvent`,
//! `onRender`). What it does lives in a file per concern, each a namespace of functions over
//! `*Application`:
//!
//! - `scene_view.zig` — the viewport while editing: drawing, overlays, grid, gizmo, camera, picking;
//! - `tiles.zig` — tilemaps read from their sources, and the brush;
//! - `play.zig` — playing the scene with the game's own logic;
//! - `document.zig` — the clipboard, undo and redo, saving, reverting, reading the scene and registry;
//! - `menus.zig` — the menu, the toolbar, the status bar, the shortcuts, the confirm dialog;
//! - `panels/` — the Hierarchy, Inspector and Log panels.
//!
//! It was one 1,500-line file holding all of that; the state stays here because every part reads it.

const std = @import("std");
const builtin = @import("builtin");
const engine = @import("egg-9");
const application = @import("application");
const imgui = @import("imgui_integration");
const game = @import("game");
const options = @import("editor_options");
const Viewport = @import("Viewport.zig");
const theme = @import("theme.zig");
const layout = @import("layout.zig");
const program_log = @import("log.zig");
const Selection = @import("Selection.zig");
const History = @import("History.zig").History(Scene);
const clipboard = @import("clipboard.zig");
const Catalog = @import("Catalog.zig");
const Widgets = @import("widgets.zig").Widgets;
const handles = @import("handles.zig");
const payload = @import("payload.zig");
const TileEdits = @import("TileEdits.zig");
const AssetBrowser = @import("AssetBrowser.zig").AssetBrowser;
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

const Application = @This();

pub const config = application.Config{
    .window_system = .{ .glfw = .{} },
    .gpu = .{ .rendering = true, .presentation = true },
};

pub const RuntimeContext = application.RuntimeContext(config);
/// The game this editor is built for, on the editor's own platform. Checked against the interface here,
/// so a game that cannot be hosted fails with a sentence naming what it lacks.
pub const Game = game.Game;
comptime {
    engine.game.validate(Game);
}
pub const Components = Game.Components;
pub const Scene = engine.scene.Scene(Components);
pub const Drawing = engine.SceneDrawing(Components);
pub const Entity = Scene.Entity;
pub const EntityUuid = engine.scene.EntityUuid;

/// The engine components the editor knows how to draw, found among the game's by **type**, not by
/// name — a game may call its transform `place`. Transform and sprite are required: without them the
/// editor has nothing to show. The rest are shown when the game has them.
pub const transform_component = engine.scene.componentOfType(Components, engine.scene.Transform) orelse
    @compileError("the game's Components need an engine.scene.Transform component");
pub const sprite_component = engine.scene.componentOfType(Components, engine.Sprite) orelse
    @compileError("the game's Components need an engine.Sprite component");
pub const body_component = engine.scene.componentOfType(Components, engine.physics.BodyDesc);
pub const name_component = engine.scene.componentOfType(Components, engine.scene.Name);
pub const tilemap_component = engine.scene.componentOfType(Components, engine.Tilemap);

runtime_ctx: RuntimeContext,
/// The window and its surface, which only the UI draws to: the scene is in the viewport.
window: engine.WindowSystem.WindowHandle,
surface: engine.Gpu.SurfaceHandle,
/// Draws the edit view into the viewport's target.
renderer: engine.Renderer2D,
gui: *imgui.Gui,
viewport: Viewport,
camera: engine.camera.Orthographic,
camera_control: engine.camera.PanZoom,
/// A middle- or right-button drag that began over the viewport, carrying the view until released.
panning: bool = false,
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
/// The Log panel's copy of the program's log, taken under its lock each frame.
log_lines: [program_log.Buffer.lines_kept]program_log.Buffer.Line = undefined,
log_show_debug: bool = false,
/// The editor's own references to what it draws — atlases and tilemaps — never whether something is
/// loaded: a map a hosted game loaded is gone when the game unloads it (`engine.AssetSet`).
owned: engine.AssetSet,
/// The game's atlases and tilemaps by name, from its registry: what the inspector's pickers offer.
catalog: Catalog,
/// The sprite picker's filter text, kept while the picker is open.
sprite_filter: [32:0]u8 = @splat(0),
asset_browser: AssetBrowser = .{},
/// The scene being edited — the single source of truth. Every frame redraws from it, so an edit in
/// the inspector is on screen the same frame with nothing to keep in step.
scene: Scene,
selection: Selection = .{},
/// A left press in the viewport, until it is released: a click picks, a drag past ImGui's threshold
/// draws a selection box.
select_drag: ?struct { start: math.Vec2f, boxing: bool = false } = null,
/// Every change to the scene, for undo and redo, and whether it differs from what was saved.
history: History,
prng: std.Random.DefaultPrng,
/// The last update's step, for ImGui's frame timing.
dt: f32 = 1.0 / 60.0,
status: engine.BoundedString(160) = .{},
show_colliders: bool = true,
show_grid: bool = true,
/// What the gizmo's handles do — W, E and R.
gizmo_operation: handles.Operation = .translate,
/// Move and turn along the entity's own axes rather than the world's. A stretch is always along its
/// own.
gizmo_local: bool = false,
/// Moves land on the grid, turns on `rotate_snap` degrees, stretches on `scale_snap`. Holding Ctrl or
/// Cmd during a drag does the opposite.
snap: bool = false,
/// The grid's step in world units: where its lines are, and what a move snaps to.
grid_step: f32 = 0.5,
/// The scene as it draws — quads in the game's order, drawn rectangles, colliders, picking — with
/// each tilemap's quads cached (`engine.SceneDrawing`).
drawing: Drawing,
/// Each tilemap drawn, as read from its source and painted since (`TileEdits.zig`).
tile_edits: TileEdits,
brush: TileEdits.Brush = .{},
show_demo: bool = false,
/// The game, while the scene is playing; `null` while editing. Its input is its own
/// (`engine.game.Hosted`): the runtime's events routed to it as to a consumer with the keyboard while
/// the viewport window is focused and the pointer while its image is hovered
/// (`engine.InputState.forwards`), with the cursor
/// mapped into its view, so keys typed into the inspector never reach it.
play: ?Hosted = null,
/// Start or stop, asked for by the UI or a failed frame and applied at the top of the next `onUpdate`.
///
/// **Never applied where it is asked for.** The UI is built in `onRender`, while this frame is being
/// recorded and before it is submitted, and stopping destroys the game's renderer: `destroy*` waits only
/// for work already submitted, so this frame would run against destroyed pipelines. `onUpdate` is
/// between frames — the last submitted, the next not begun.
pending: ?enum { play, stop } = null,

const log = std.log.scoped(.editor);

pub const rotate_snap = 15;
pub const scale_snap = 0.25;

/// The game playing the scene, its input, and whether it is paused.
pub const Hosted = engine.game.Hosted(Game);

pub fn onInit(ctx: *RuntimeContext) !Application {
    const window = try ctx.windowSystem().createWindow(.{ .size = .{ .width = 1280, .height = 800 }, .title = "egg-9 editor" });
    errdefer ctx.windowSystem().destroyWindow(window);
    const surface = try ctx.present().createSurfaceForWindow(window);
    errdefer ctx.present().destroySurface(surface);
    // The game's filter, so the viewport shows its art as the game does.
    var renderer = try engine.Renderer2D.init(ctx.allocator, ctx.gpu(), .{ .filter = Game.art.filter });
    errdefer renderer.deinit();

    const ini_path = layoutFile(ctx);
    errdefer if (ini_path) |path| ctx.allocator.free(path);

    // The only thing drawing to the surface, so it clears it; the scene is an image in a window.
    const gui = try imgui.Gui.create(ctx.allocator, .{
        .window_system = ctx.windowSystem(),
        .window = window,
        .gpu = ctx.gpu(),
        .output = .{ .surface = surface },
        .ini_path = ini_path,
        .clear_color = .{ .float = theme.background },
        .style = &theme.apply,
        .font = .{ .ttf = @embedFile("inter_ttf"), .size = theme.font_size },
        // Pixel art in a window stays pixel art, as the game shows it.
        .image_filter = Game.art.filter,
    });
    errdefer gui.destroy();
    // Dragging inside the viewport is the scene's — a pan, a box select — not a move of its window.
    ig.getIO().?.config_windows_move_from_title_bar_only = true;
    var viewport = Viewport.init(ctx.gpu(), try gui.outputFormat());
    errdefer viewport.deinit();

    var owned: engine.AssetSet = .init(ctx.allocator, ctx.assets());
    errdefer owned.deinit();

    var catalog = document.readCatalog(ctx.allocator, ctx.io);
    errdefer catalog.deinit();

    var scene = try document.readScene(ctx.allocator, ctx.io);
    errdefer scene.deinit();

    var seed: [8]u8 = undefined;
    ctx.io.random(&seed);

    var app = Application{
        .runtime_ctx = ctx.*,
        .window = window,
        .surface = surface,
        .renderer = renderer,
        .gui = gui,
        .viewport = viewport,
        .ini_path = ini_path,
        // The game's starting scale, with room to zoom out over a whole level and in on one sprite.
        .camera = .init(.{ .projection = .{ .fixed_scale = Game.art.pixels_per_unit } }),
        .camera_control = .{ .pan_speed = 8, .zoom_range = .{ Game.art.pixels_per_unit / 8, Game.art.pixels_per_unit * 8 } },
        .owned = owned,
        .catalog = catalog,
        .scene = scene,
        .history = .init(ctx.allocator),
        .tile_edits = .init(ctx.allocator),
        .drawing = .init(ctx.allocator, Game.art.world_per_pixel),
        .prng = .init(std.mem.readInt(u64, &seed, .little)),
    };
    app.setStatus("opened {s}", .{options.scene_path});
    return app;
}

pub fn onDeinit(self: *Application) void {
    // The game first: it renders into the viewport's target, destroyed below.
    if (self.play) |*play| play.stop();
    self.viewport.deinit();
    self.drawing.deinit();
    if (self.brush.stroke) |stroke| self.runtime_ctx.allocator.free(stroke.before);
    self.tile_edits.deinit();
    self.selection.deinit(self.runtime_ctx.allocator);
    self.history.deinit();
    self.scene.deinit();
    self.catalog.deinit();
    self.owned.deinit();
    // ImGui writes the layout file as it goes, so the path outlives the context.
    self.gui.destroy();
    if (self.ini_path) |path| self.runtime_ctx.allocator.free(path);
    self.renderer.deinit();
    self.runtime_ctx.present().destroySurface(self.surface);
    self.runtime_ctx.windowSystem().destroyWindow(self.window);
}

pub fn onUpdate(self: *Application, time_step: std.Io.Duration) !void {
    self.dt = engine.time.seconds(time_step);
    // Here, between frames, because recreating the target waits for the device: see `applyResize`.
    self.viewport.applyResize() catch |err| log.err("viewport: {t}", .{err});
    if (self.pending) |transition| {
        self.pending = null;
        switch (transition) {
            .play => playing.startPlay(self),
            .stop => playing.stopPlay(self, "stopped", .{}),
        }
    }

    if (self.play) |*play| {
        const request = play.tick(time_step, self.viewport.size) catch |err| {
            log.err("game update failed: {t}", .{err});
            playing.stopPlay(self, "stopped: the game's update failed ({t})", .{err});
            return;
        };
        if (request == .quit) playing.stopPlay(self, "stopped by the game", .{});
    }
}

pub fn onEvent(self: *Application, event: engine.WindowSystem.Event) !void {
    self.gui.handleEvent(event);
    if (self.play) |*play| {
        // Not `Gui.captures`: with the scene in a window of the UI, ImGui wants the keyboard whenever that
        // window is focused, and would keep every key from the game. The game has the keyboard while the
        // viewport is focused and the pointer while its image is hovered — last frame's, since events
        // arrive before this frame's UI is built.
        if (engine.InputState.forwards(event, self.viewport.focused, self.viewport.hovered)) {
            play.feed(playing.forGame(self, event));
        }
    }
    switch (event) {
        // Not at once with unsaved edits: the window-system close is only a request, and the editor
        // answers it once the user has (`confirmDialog`).
        .window_quit => if (self.history.dirty()) {
            self.confirm = .quit;
        } else self.runtime_ctx.quit(),
        else => {},
    }
}

pub fn onRender(self: *Application, frame: engine.Frame) !void {
    try self.gui.newFrame(self.dt);
    imgui.gizmo.beginFrame();
    // Every edit this frame — and on until no widget is held — is one session of the history.
    try self.history.begin(&self.scene);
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
    if (self.pending) |transition| if (transition == .play) ig.setWindowFocusStr(Viewport.window_name);
    try hierarchy_panel.hierarchyPanel(self);
    inspector_panel.inspectorPanel(self);
    log_panel.logPanel(self);
    if (self.front_assets > 0) {
        self.front_assets -= 1;
        if (self.front_assets == 0) ig.setNextWindowFocus();
    }
    self.asset_browser.show(&self.catalog, &self.owned, self.gui);
    try menus.confirmDialog(self);
    if (self.show_demo) ig.showDemoWindow(&self.show_demo);
    try scene_view.viewportWindow(self);

    // A gesture ends when nothing is held — no widget, no handle: a drag is one step back, not one per
    // frame. ImGuizmo is not an ImGui item, so its drag is asked about separately.
    if (!ig.isAnyItemActive() and !imgui.gizmo.isUsing()) try self.history.commit(&self.scene);

    if (self.viewport.output()) |output| {
        if (self.play) |*play| {
            // The game draws itself, through its own camera, into the viewport. The authored scene and
            // its overlays wait until play stops.
            play.render(frame, output) catch |err| {
                log.err("game render failed: {t}", .{err});
                self.setStatus("stopping: the game's render failed ({t})", .{err});
                self.pending = .stop;
            };
        } else {
            try self.renderer.render(frame, self.camera, output);
        }
    }
    try self.gui.render(frame);
}

/// The settings file for the window layout, in the user's settings directory, which is made if it is
/// missing. `null` — with a warning — when there is none: the editor then works with the default layout
/// every run rather than writing somewhere arbitrary, like its working directory.
fn layoutFile(ctx: *RuntimeContext) ?[:0]u8 {
    const dir = ctx.userConfigDir(ctx.allocator, "egg-9") catch |err| {
        log.warn("no settings directory ({t}); the window layout will not be remembered", .{err});
        return null;
    };
    defer ctx.allocator.free(dir);
    std.Io.Dir.cwd().createDirPath(ctx.io, dir) catch |err| {
        log.warn("cannot create {s} ({t}); the window layout will not be remembered", .{ dir, err });
        return null;
    };
    return std.fmt.allocPrintSentinel(ctx.allocator, "{s}/editor-layout-v{d}.ini", .{ dir, layout.version }, 0) catch null;
}

/// The status bar's message, and a line in the log, so the history is there to scroll back through.
pub fn setStatus(self: *Application, comptime format: []const u8, args: anytype) void {
    var buffer: [160]u8 = undefined;
    const text = std.fmt.bufPrint(&buffer, format, args) catch buffer[0..];
    self.status.set(text) catch {};
    log.info("{s}", .{text});
}

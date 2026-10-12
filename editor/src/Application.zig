const std = @import("std");
const builtin = @import("builtin");
const engine = @import("egg-9");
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
const Widgets = @import("widgets.zig").Widgets(config);
const handles = @import("handles.zig");
const payload = @import("payload.zig");
const TileEdits = @import("TileEdits.zig");
const AssetBrowser = @import("AssetBrowser.zig").AssetBrowser(config);
const grid = @import("grid.zig");

const ig = imgui.ig;
const math = engine.math;

const Application = @This();

pub const config = engine.application.Config{
    .window_system = .{ .glfw = .{} },
    .gpu = .{ .vulkan = .{ .enable_rendering = true, .enable_presentation = true } },
};

const RuntimeContext = engine.application.RuntimeContext(config);
/// The game this editor is built for, on the editor's own platform. Checked against the interface here,
/// so a game that cannot be hosted fails with a sentence naming what it lacks.
const Game = game.Game(config);
comptime {
    engine.game.validate(config, Game);
}
const Components = Game.Components;
const Scene = engine.scene.Scene(Components);
const Entity = Scene.Entity;
const EntityUuid = engine.scene.EntityUuid;

/// The engine components the editor knows how to draw, found among the game's by **type**, not by
/// name — a game may call its transform `place`. Transform and sprite are required: without them the
/// editor has nothing to show. The rest are shown when the game has them.
const transform_component = engine.scene.componentOfType(Components, engine.scene.Transform) orelse
    @compileError("the game's Components need an engine.scene.Transform component");
const sprite_component = engine.scene.componentOfType(Components, engine.Sprite) orelse
    @compileError("the game's Components need an engine.Sprite component");
const body_component = engine.scene.componentOfType(Components, engine.physics.BodyDesc);
const name_component = engine.scene.componentOfType(Components, engine.scene.Name);
const tilemap_component = engine.scene.componentOfType(Components, engine.Tilemap);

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
atlases: engine.AtlasSet(config),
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
/// Each tilemap entity's quads, rebuilt only when its component or transform changes — so a bad
/// sprite name in a tileset is logged once, not every frame.
tile_cache: std.AutoHashMapUnmanaged(EntityUuid, TileCache) = .empty,
/// The editor's references to the tilemaps it draws — its own, not whether a map is loaded: a map
/// a hosted game loaded is gone when the game unloads it.
tilemaps: engine.TilemapSet(config),
/// Each tilemap drawn, as read from its source and painted since (`TileEdits.zig`).
tile_edits: TileEdits,
brush: TileEdits.Brush = .{},
show_demo: bool = false,
/// The game, while the scene is playing; `null` while editing.
play: ?Play = null,
/// Start or stop, asked for by the UI or a failed frame and applied at the top of the next `onUpdate`.
///
/// **Never applied where it is asked for.** The UI is built in `onRender`, while this frame is being
/// recorded and before it is submitted, and stopping destroys the game's renderer: `destroy*` waits only
/// for work already submitted, so this frame would run against destroyed pipelines. `onUpdate` is
/// between frames — the last submitted, the next not begun.
pending: ?enum { play, stop } = null,

const log = std.log.scoped(.editor);

const rotate_snap = 15;
const scale_snap = 0.25;

/// The game playing the scene, and what it reads.
const Play = struct {
    game: Game,
    /// The game's own input: the runtime's events routed to it by `Viewport.routeToGame`, with the
    /// cursor mapped into its view, so keys typed into the inspector never reach it. Its edges are cleared
    /// at the end of every `onUpdate`.
    input: engine.InputState = .{},
    /// The editor decides when to call `update`, so pausing is not calling it.
    paused: bool = false,
    /// While paused, call `update` exactly once more.
    step: bool = false,
};

const TileCache = struct {
    component: engine.Tilemap,
    transform: engine.scene.Transform,
    /// The map's `TileEdits` revision the quads were built from: a stroke changes the cells and not the
    /// component.
    revision: u32,
    /// Empty when the tilemap could not be built; the error is what `inspectorPanel` shows.
    quads: []engine.Renderer2D.Quad,
    failure: ?anyerror,
};

pub fn onInit(ctx: *RuntimeContext) !Application {
    const window = try ctx.windowSystem().createWindow(.{ .size = .{ .width = 1280, .height = 800 }, .title = "egg-9 editor" });
    errdefer ctx.windowSystem().destroyWindow(window);
    const surface = try ctx.present().createSurfaceForWindow(window);
    errdefer ctx.present().destroySurface(surface);
    // The game's filter, so the viewport shows its art as the game does.
    var renderer = try engine.Renderer2D.init(ctx.allocator, ctx.gpu(), .{ .filter = game.filter });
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
        .image_filter = game.filter,
    });
    errdefer gui.destroy();
    // Dragging inside the viewport is the scene's — a pan, a box select — not a move of its window.
    ig.getIO().?.config_windows_move_from_title_bar_only = true;
    var viewport = Viewport.init(ctx.gpu(), try gui.outputFormat());
    errdefer viewport.deinit();

    var atlases: engine.AtlasSet(config) = .init(ctx.allocator, ctx.assets());
    errdefer atlases.deinit();
    var tilemaps: engine.TilemapSet(config) = .init(ctx.allocator, ctx.assets());
    errdefer tilemaps.deinit();

    var catalog = readCatalog(ctx.allocator, ctx.io);
    errdefer catalog.deinit();

    var scene = try readScene(ctx.allocator, ctx.io);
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
        .camera = .init(.{ .projection = .{ .fixed_scale = game.pixels_per_unit } }),
        .camera_control = .{ .pan_speed = 8, .zoom_range = .{ game.pixels_per_unit / 8, game.pixels_per_unit * 8 } },
        .atlases = atlases,
        .catalog = catalog,
        .tilemaps = tilemaps,
        .scene = scene,
        .history = .init(ctx.allocator),
        .tile_edits = .init(ctx.allocator),
        .prng = .init(std.mem.readInt(u64, &seed, .little)),
    };
    app.setStatus("opened {s}", .{options.scene_path});
    return app;
}

pub fn onDeinit(self: *Application) void {
    // The game first: it renders into the viewport's target, destroyed below.
    if (self.play) |*play| play.game.deinit();
    self.viewport.deinit();
    var cached = self.tile_cache.valueIterator();
    while (cached.next()) |entry| self.runtime_ctx.allocator.free(entry.quads);
    self.tile_cache.deinit(self.runtime_ctx.allocator);
    self.tilemaps.deinit();
    if (self.brush.stroke) |stroke| self.runtime_ctx.allocator.free(stroke.before);
    self.tile_edits.deinit();
    self.selection.deinit(self.runtime_ctx.allocator);
    self.history.deinit();
    self.scene.deinit();
    self.catalog.deinit();
    self.atlases.deinit();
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
            .play => self.startPlay(),
            .stop => self.stopPlay("stopped", .{}),
        }
    }

    if (self.play) |*play| {
        if (!play.paused or play.step) {
            play.step = false;
            const request = play.game.update(play.input.input(), time_step, self.viewport.size) catch |err| {
                log.err("game update failed: {t}", .{err});
                self.stopPlay("stopped: the game's update failed ({t})", .{err});
                return;
            };
            if (request == .quit) {
                self.stopPlay("stopped by the game", .{});
                return;
            }
        }
        // Every frame, paused or not, after the game has read this frame's edges and before the next
        // frame's events arrive in `onEvent`. The runtime's rule is "clear before the drain, never after
        // it" (`src/core/CLAUDE.md`); the next drain is the next frame's events, so clearing here is the
        // same point, not the inversion that rule forbids.
        play.input.beginFrame();
    }
}

/// Start playing a copy of the scene as it is now, unsaved edits included.
fn startPlay(self: *Application) void {
    var copy = self.playableScene() catch return;
    defer copy.deinit();
    const services: engine.game.Services(config) = .{
        .allocator = self.runtime_ctx.allocator,
        .io = self.runtime_ctx.io,
        .gpu = self.runtime_ctx.gpu(),
        .assets = self.runtime_ctx.assets(),
    };
    const hosted = Game.init(services, &copy) catch |err| {
        self.setStatus("cannot play: {t}", .{err});
        return;
    };
    self.play = .{ .game = hosted };
    self.setStatus("playing", .{});
}

/// What the game is handed: `Scene.canonicalCopy`, the scene as a standalone run would load it after a
/// save — entities in uuid order, which breaks depth ties, not the order they were added here. A scene
/// that cannot be saved cannot be played either, and says why.
fn playableScene(self: *Application) !Scene {
    var diagnostics: engine.scene.Diagnostics = .{};
    return self.scene.canonicalCopy(&diagnostics) catch |err| {
        self.setStatus("cannot play: {t} {f}", .{ err, diagnostics });
        return err;
    };
}

/// Drop the game and everything it built. Ownership is explicit, so there is nothing to reset by hand:
/// the authored scene was never the game's, and the assets it loaded are counted, so the editor's
/// atlases and tilemaps outlive it.
fn stopPlay(self: *Application, comptime format: []const u8, args: anytype) void {
    const play = if (self.play) |*play| play else return;
    play.game.deinit();
    self.play = null;
    self.setStatus(format, args);
}

fn togglePlay(self: *Application) void {
    self.pending = if (self.play == null) .play else .stop;
}

fn togglePause(self: *Application) void {
    const play = if (self.play) |*play| play else return;
    play.paused = !play.paused;
    play.step = false;
}

fn stepOnce(self: *Application) void {
    const play = if (self.play) |*play| play else return;
    if (play.paused) play.step = true;
}

pub fn onEvent(self: *Application, event: engine.WindowSystem.Event) !void {
    self.gui.handleEvent(event);
    if (self.play) |*play| {
        if (Viewport.routeToGame(event, self.viewport.focused, self.viewport.hovered)) {
            play.input.apply(self.forGame(event));
        }
    }
    switch (event) {
        // The surface's half of a resize; the viewport follows its window by itself.
        .window_resized => |resized| if (resized.window.eql(self.window)) try self.runtime_ctx.gpu().resizeSurface(self.surface, resized.size),
        // Not at once with unsaved edits: the window-system close is only a request, and the editor
        // answers it once the user has (`confirmDialog`).
        .window_quit => if (self.history.dirty()) {
            self.confirm = .quit;
        } else self.runtime_ctx.quit(),
        else => {},
    }
}

/// An event as the game in the viewport sees it: a cursor position from its view's top-left, in screen
/// coordinates (`Input`'s units), through the image wherever the window is.
fn forGame(self: *const Application, event: engine.WindowSystem.Event) engine.WindowSystem.Event {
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

pub fn onRender(self: *Application, frame: engine.Frame) !void {
    try self.gui.newFrame(self.dt);
    imgui.gizmo.beginFrame();
    // Every edit this frame — and on until no widget is held — is one session of the history.
    try self.history.begin(&self.scene);
    try self.menuBar();
    // The bars before the dockspace, which fills what they leave of the window.
    self.toolbar();
    self.statusBar();
    const main_viewport = ig.getMainViewport().?;
    const dockspace = layout.dockspaceId();
    if (self.reset_layout) {
        layout.build(dockspace, main_viewport.work_size);
        self.reset_layout = false;
        self.front_assets = 2;
    } else if (layout.ensure(dockspace, main_viewport.work_size)) self.front_assets = 2;
    _ = ig.dockSpaceOverViewportEx(dockspace, main_viewport, .{}, null);

    // Starting play hands the game the keyboard: it reads keys while the viewport window is focused
    // (`Viewport.routeToGame`), and choosing Play from the menu leaves the focus on whatever had it.
    if (self.pending) |transition| if (transition == .play) ig.setWindowFocusStr(Viewport.window_name);
    try self.hierarchyPanel();
    self.inspectorPanel();
    self.logPanel();
    if (self.front_assets > 0) {
        self.front_assets -= 1;
        if (self.front_assets == 0) ig.setNextWindowFocus();
    }
    self.asset_browser.show(&self.catalog, &self.atlases, self.gui);
    try self.confirmDialog();
    if (self.show_demo) ig.showDemoWindow(&self.show_demo);
    try self.viewportWindow();

    // A gesture ends when nothing is held — no widget, no handle: a drag is one step back, not one per
    // frame. ImGuizmo is not an ImGui item, so its drag is asked about separately.
    if (!ig.isAnyItemActive() and !imgui.gizmo.isUsing()) try self.history.commit(&self.scene);

    if (self.viewport.output()) |output| {
        if (self.play) |*play| {
            // The game draws itself, through its own camera, into the viewport. The authored scene and
            // its overlays wait until play stops.
            play.game.render(frame, output) catch |err| {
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

/// The viewport window: the scene's image, and — while editing — the scene's draws, its overlays, and
/// the camera and picking, all through the image's rectangle.
fn viewportWindow(self: *Application) !void {
    ig.pushStyleVarImVec2(.window_padding, .{ .x = 0, .y = 0 });
    ig.setNextWindowSize(.{ .x = 800, .y = 500 }, .first_use_ever);
    const open = ig.begin(Viewport.window_name, null, Viewport.window_flags);
    ig.popStyleVar();
    defer ig.end();
    if (!open) return;
    self.viewport.show(self.gui);
    if (self.play != null) return;
    // An asset dragged from the Assets panel becomes an entity where it is dropped.
    if (ig.beginDragDropTarget()) {
        defer ig.endDragDropTarget();
        if (payload.accept(engine.SpriteRef, payload.sprite)) |ref| try self.place(ref.name.text(), .{ .sprite = ref });
        if (payload.accept(engine.asset.TilemapHandle, payload.tilemap)) |map| {
            const entry = Catalog.find(Catalog.Tilemap, self.catalog.tilemaps, map);
            try self.place(if (entry) |found| found.name else "tilemap", .{ .tilemap = map });
        }
    }

    // The scene, redrawn from the authored data every frame. Recorded here, while the window is current,
    // so the overlays land on its draw list and are clipped to it: the grid, then outlines, then the
    // handles on top, then the selection box.
    const draw_list = ig.getWindowDrawList().?;
    if (self.show_grid) self.drawGrid(draw_list);
    var drawn = self.scene.query(&.{ transform_component, sprite_component });
    while (drawn.next()) |item| {
        const quad = self.resolve(item.uuid) catch continue;
        try self.renderer.draw(quad);
        self.drawOverlay(draw_list, item.uuid, quad);
    }
    if (tilemap_component) |component| {
        var maps = self.scene.query(&.{ transform_component, component });
        while (maps.next()) |item| {
            const cache = try self.tiles(item.uuid);
            for (cache.quads) |quad| try self.renderer.draw(quad);
            self.drawTilemapOverlay(draw_list, item.uuid);
        }
    }
    // After the outlines so the handles are on top, and before picking, which asks whether a click
    // was the gizmo's. While the brush is on, the left button is the brush's instead.
    const painting = try self.paintInput(draw_list);
    if (!painting) self.gizmoInput(draw_list);
    self.viewportInput(painting);
}

/// The tile brush, on the primary selection's tilemap: the cell under the cursor outlined, a left drag
/// painting the brush's tile, a right drag or Shift erasing. A stroke — press to release — is one undo
/// step. Returns whether the brush has the mouse this frame.
fn paintInput(self: *Application, draw_list: *ig.DrawList) !bool {
    const target = self.paintTarget() orelse {
        try self.endStroke();
        return false;
    };
    const map = self.tile_edits.get(target.tilemap.map) orelse return false;
    const io = ig.getIO().?;
    const world = self.camera.screenToWorld(self.viewport.pixelAt(.{ .x = io.mouse_pos.x, .y = io.mouse_pos.y }), self.viewport.size);
    const current = map.current();
    const cell = engine.tilemap.cellAt(&current, target.transform, target.tilemap.cell_size, world);
    const erasing = ig.isMouseDown(.right) or io.key_shift;

    if (self.viewport.hovered and (ig.isMouseClicked(.left) or ig.isMouseClicked(.right)) and self.brush.stroke == null) {
        self.brush.stroke = .{ .map = target.tilemap.map, .before = try self.runtime_ctx.allocator.dupe(u16, map.cells) };
    }
    if (self.brush.stroke != null and (ig.isMouseDown(.left) or ig.isMouseDown(.right))) {
        if (cell) |at| _ = self.tile_edits.paint(target.tilemap.map, at.x, at.y, if (erasing) 0 else self.brush.tile);
        self.syncTiles();
    } else try self.endStroke();

    if (cell) |at| {
        const x: f32 = @floatFromInt(at.x);
        const y: f32 = @floatFromInt(at.y);
        const size = target.tilemap.cell_size;
        const corners = [4]math.Vec2f{
            engine.tilemap.cellToWorld(target.transform, size, x - 0.5, y - 0.5),
            engine.tilemap.cellToWorld(target.transform, size, x + 0.5, y - 0.5),
            engine.tilemap.cellToWorld(target.transform, size, x + 0.5, y + 0.5),
            engine.tilemap.cellToWorld(target.transform, size, x - 0.5, y + 0.5),
        };
        self.outline(draw_list, corners, if (erasing) theme.collider else theme.selection, 2);
    }
    return true;
}

/// The tilemap the brush paints: the primary selection's, while painting is on and it can be painted.
fn paintTarget(self: *Application) ?struct { tilemap: engine.Tilemap, transform: engine.scene.Transform } {
    if (!self.brush.painting) return null;
    const component = tilemap_component orelse return null;
    const primary = self.selection.primary orelse return null;
    const tilemap = self.scene.get(primary, component) orelse return null;
    const transform = self.scene.get(primary, transform_component) orelse return null;
    if (self.tile_edits.get(tilemap.map) == null) return null;
    return .{ .tilemap = tilemap.*, .transform = transform.* };
}

/// The stroke under way is over: what it painted joins the open session as one change.
fn endStroke(self: *Application) !void {
    const stroke = self.brush.stroke orelse return;
    self.brush.stroke = null;
    defer self.runtime_ctx.allocator.free(stroke.before);
    const map = self.tile_edits.get(stroke.map) orelse return;
    if (std.mem.eql(u16, stroke.before, map.cells)) return;
    try self.history.recordTiles(stroke.map, stroke.before, map.cells);
}

/// A new entity under the cursor — snapped to the grid while snapping is on — drawing what was dropped,
/// named after it, and selected. Depth 0: in front of everything the sandbox draws behind its play
/// layer, where a dropped thing is seen.
fn place(self: *Application, name: []const u8, what: union(enum) { sprite: engine.SpriteRef, tilemap: engine.asset.TilemapHandle }) !void {
    const mouse = ig.getIO().?.mouse_pos;
    var at = self.camera.screenToWorld(self.viewport.pixelAt(.{ .x = mouse.x, .y = mouse.y }), self.viewport.size);
    if (self.snapping()) at = .{ .x = grid.snapped(at.x, self.grid_step), .y = grid.snapped(at.y, self.grid_step) };
    var entity: Entity = .{};
    @field(entity, @tagName(transform_component)) = .{ .position = .{ .x = at.x, .y = at.y, .z = 0 } };
    switch (what) {
        .sprite => |ref| @field(entity, @tagName(sprite_component)) = .{ .ref = ref },
        .tilemap => |map| {
            const component = tilemap_component orelse {
                self.setStatus("cannot place a tilemap: the game's components have no engine.Tilemap", .{});
                return;
            };
            @field(entity, @tagName(component)) = .{ .map = map };
        },
    }
    if (name_component) |component| @field(entity, @tagName(component)) = engine.scene.Name.fromText(name[0..@min(name.len, engine.scene.Name.capacity)]) catch null;
    const uuid = try self.scene.create(self.prng.random(), entity);
    try self.selection.set(self.runtime_ctx.allocator, uuid);
    self.setStatus("placed {s}", .{name});
}

/// Whether a move or a drop snaps: the toolbar's toggle, inverted while Ctrl or Cmd is held.
fn snapping(self: *const Application) bool {
    const io = ig.getIO().?;
    return self.snap != (io.key_ctrl or io.key_super);
}

/// The handles on the primary selection. A drag moves, turns or stretches it, and the rest of the
/// selection with it about its position (`handles.carry`).
fn gizmoInput(self: *Application, draw_list: *ig.DrawList) void {
    const rect = self.viewport.rect;
    imgui.gizmo.setDrawList(draw_list);
    imgui.gizmo.setRect(.{ .x = rect.min.x, .y = rect.min.y }, .{ .x = rect.size.x, .y = rect.size.y });
    if (self.viewport.size.width == 0 or self.viewport.size.height == 0) return;
    const primary = self.selection.primary orelse return;
    const transform = self.scene.get(primary, transform_component) orelse return;

    const snap_on = self.snapping();
    const operation = self.gizmo_operation;
    // A move is snapped to the grid by `handles.apply`, not by ImGuizmo, which counts steps from where
    // the drag began.
    const step: f32 = switch (operation) {
        .translate => 0,
        .rotate => rotate_snap,
        .scale => scale_snap,
    };
    const snap = [3]f32{ step, step, step };
    const view = imgui.gizmo.matrices(self.camera, self.viewport.size);
    const handed = handles.compose(transform.*);
    var matrix = handed;
    const changed = imgui.gizmo.manipulate(
        &view,
        switch (operation) {
            .translate => .translate,
            .rotate => .rotate,
            .scale => .scale,
        },
        if (self.gizmo_local or operation == .scale) .local else .world,
        &matrix,
        if (snap_on and operation != .translate) &snap else null,
    );
    if (!changed) return;
    const before = transform.*;
    transform.* = handles.apply(operation, before, handed, matrix, if (snap_on) self.grid_step else null);
    for (self.selection.uuids()) |uuid| {
        if (uuid.eql(primary)) continue;
        const other = self.scene.get(uuid, transform_component) orelse continue;
        other.* = handles.carry(operation, before, transform.*, other.*);
    }
}

/// World-aligned lines on the grid's step, thinned as the view zooms out (`grid.spacing`), with the
/// lines through the origin in the axis colours.
fn drawGrid(self: *Application, draw_list: *ig.DrawList) void {
    if (self.viewport.size.width == 0 or self.viewport.size.height == 0) return;
    const bounds = self.camera.worldBounds(self.viewport.size);
    // How far apart one unit is on screen, measured rather than derived, so the camera's zoom, scale
    // and the image's stretch while a resize settles all count.
    const origin = self.toScreen(.{ .x = 0, .y = 0 });
    const unit = self.toScreen(.{ .x = 1, .y = 0 });
    const gap = grid.spacing(self.grid_step, std.math.hypot(unit.x - origin.x, unit.y - origin.y));
    const columns = grid.lines(bounds.min.x, bounds.max.x, gap);
    const rows = grid.lines(bounds.min.y, bounds.max.y, gap);
    var index = columns.first;
    while (index <= columns.last) : (index += 1) {
        const x = @as(f32, @floatFromInt(index)) * gap;
        draw_list.addLine(self.toScreen(.{ .x = x, .y = bounds.min.y }), self.toScreen(.{ .x = x, .y = bounds.max.y }), if (index == 0) theme.grid_y_axis else theme.grid);
    }
    index = rows.first;
    while (index <= rows.last) : (index += 1) {
        const y = @as(f32, @floatFromInt(index)) * gap;
        draw_list.addLine(self.toScreen(.{ .x = bounds.min.x, .y = y }), self.toScreen(.{ .x = bounds.max.x, .y = y }), if (index == 0) theme.grid_x_axis else theme.grid);
    }
}

/// The edit view's controls, over the viewport: the wheel zooms about the cursor, a middle- or
/// right-button drag carries the view with the cursor, the arrow keys pan while the window has the
/// keyboard, and a left click picks.
fn viewportInput(self: *Application, painting: bool) void {
    const io = ig.getIO().?;
    const mouse = math.Vec2f{ .x = io.mouse_pos.x, .y = io.mouse_pos.y };
    // While painting the left button and the right are the brush's: no picking, and only the middle
    // button pans.
    if (!painting) self.selectInput(mouse);
    if (self.viewport.hovered) {
        if (io.mouse_wheel != 0) self.camera_control.apply(&self.camera, .{
            .scroll = io.mouse_wheel,
            .anchor = .{ .pixel = self.viewport.pixelAt(mouse), .target_size = self.viewport.size },
        }, self.dt);
        if (ig.isMouseClicked(.middle) or (!painting and ig.isMouseClicked(.right))) self.panning = true;
    }
    if (self.panning) {
        if (!ig.isMouseDown(.middle) and !ig.isMouseDown(.right)) {
            self.panning = false;
        } else {
            const from = math.Vec2f{ .x = mouse.x - io.mouse_delta.x, .y = mouse.y - io.mouse_delta.y };
            engine.camera.PanZoom.drag(&self.camera, self.viewport.pixelAt(from), self.viewport.pixelAt(mouse), self.viewport.size);
        }
    }
    if (self.viewport.focused) {
        var intent: engine.camera.PanZoom.Intent = .{};
        // Not WASD: W, E and R choose the gizmo's handles, as in every editor that has them.
        if (ig.isKeyDown(.left_arrow)) intent.pan.x -= 1;
        if (ig.isKeyDown(.right_arrow)) intent.pan.x += 1;
        if (ig.isKeyDown(.down_arrow)) intent.pan.y -= 1;
        if (ig.isKeyDown(.up_arrow)) intent.pan.y += 1;
        self.camera_control.apply(&self.camera, intent, self.dt);
    }
}

fn menuBar(self: *Application) !void {
    try self.shortcuts();
    if (!ig.beginMainMenuBar()) return;
    defer ig.endMainMenuBar();
    if (ig.beginMenu("File")) {
        defer ig.endMenu();
        if (ig.menuItemEx("Save", "Ctrl+S", false, true)) try self.save();
        if (ig.menuItemEx("Revert", null, false, self.history.dirty())) self.confirm = .revert;
    }
    if (ig.beginMenu("Edit")) {
        defer ig.endMenu();
        const editing = self.play == null;
        const selected = self.selection.count() > 0;
        if (ig.menuItemEx("Undo", "Ctrl+Z", false, editing and self.history.canUndo())) try self.undo();
        if (ig.menuItemEx("Redo", "Ctrl+Shift+Z", false, editing and self.history.canRedo())) try self.redo();
        ig.separator();
        if (ig.menuItemEx("Cut", "Ctrl+X", false, editing and selected)) try self.cutSelection();
        if (ig.menuItemEx("Copy", "Ctrl+C", false, selected)) try self.copySelection();
        if (ig.menuItemEx("Paste", "Ctrl+V", false, editing)) try self.pasteClipboard();
        if (ig.menuItemEx("Duplicate", "Ctrl+D", false, editing and selected)) try self.duplicateSelection();
        if (ig.menuItemEx("Delete", "Del", false, editing and selected)) self.deleteSelection();
        ig.separator();
        if (ig.menuItemEx("Select all", "Ctrl+A", false, editing)) try self.selectAll();
        if (ig.menuItemEx("Frame selection", "F", false, selected)) self.frameSelection();
    }
    if (ig.beginMenu("View")) {
        defer ig.endMenu();
        _ = ig.menuItemBoolPtr("Colliders", null, &self.show_colliders, true);
        _ = ig.menuItemBoolPtr("Grid", "G", &self.show_grid, true);
        _ = ig.menuItemBoolPtr("ImGui demo", null, &self.show_demo, true);
        ig.separator();
        if (ig.menuItem("Reset layout")) self.reset_layout = true;
    }
    if (ig.beginMenu("Play")) {
        defer ig.endMenu();
        const playing = self.play != null;
        const paused = if (self.play) |play| play.paused else false;
        if (ig.menuItemEx(if (playing) "Stop" else "Play", "F5", false, true)) self.togglePlay();
        if (ig.menuItemEx(if (paused) "Resume" else "Pause", "F6", false, playing)) self.togglePause();
        if (ig.menuItemEx("Step", "F10", false, paused)) self.stepOnce();
    }
}

/// Under the menu: play controls, and what the viewport shows.
fn toolbar(self: *Application) void {
    defer ig.end();
    if (!ig.internal.beginViewportSideBar("##toolbar", ig.getMainViewport().?, .up, ig.getFrameHeight() + 8, .{ .no_scrollbar = true, .no_saved_settings = true })) return;
    const playing = self.play != null;
    const paused = if (self.play) |play| play.paused else false;
    if (ig.button(if (playing) "Stop" else "Play")) self.togglePlay();
    ig.sameLine();
    ig.beginDisabled(!playing);
    if (ig.button(if (paused) "Resume" else "Pause")) self.togglePause();
    ig.sameLine();
    ig.beginDisabled(!paused);
    if (ig.button("Step")) self.stepOnce();
    ig.endDisabled();
    ig.endDisabled();
    ig.sameLine();
    ig.textDisabled("|");
    ig.sameLine();
    // The gizmo's handles; the current one is drawn pressed.
    inline for (.{ .{ "Move", "W", handles.Operation.translate }, .{ "Rotate", "E", handles.Operation.rotate }, .{ "Scale", "R", handles.Operation.scale } }) |tool| {
        if (modeButton(tool[0], self.gizmo_operation == tool[2])) self.gizmo_operation = tool[2];
        ig.setItemTooltip(tool[0] ++ " (" ++ tool[1] ++ ")");
        ig.sameLine();
    }
    _ = ig.checkbox("Local", &self.gizmo_local);
    ig.setItemTooltip("Move and turn along the entity's own axes rather than the world's");
    ig.sameLine();
    ig.textDisabled("|");
    ig.sameLine();
    _ = ig.checkbox("Grid", &self.show_grid);
    ig.sameLine();
    _ = ig.checkbox("Snap", &self.snap);
    ig.setItemTooltip("Moves land on the grid, turns on 15 degrees, stretches on 0.25. Hold Ctrl or Cmd to do the opposite.");
    ig.sameLine();
    ig.setNextItemWidth(4 * ig.getFrameHeight());
    _ = ig.dragFloatEx("##step", &self.grid_step, 0.05, 0.05, 64, "step %.2f", .{ .clamp_on_input = true });
    ig.setItemTooltip("The grid's step in world units");
    ig.sameLine();
    ig.textDisabled("|");
    ig.sameLine();
    _ = ig.checkbox("Colliders", &self.show_colliders);
}

/// A toolbar button for a mode, drawn pressed while it is the current one.
fn modeButton(label: [:0]const u8, on: bool) bool {
    if (on) ig.pushStyleColorImVec4(.button, ig.getStyle().?.colors[@intFromEnum(ig.Col.button_active)]);
    defer if (on) ig.popStyleColor();
    return ig.button(label);
}

/// Along the bottom: the scene and whether it is saved, what the editor last did, play state, frame rate.
/// The program's log — the editor's own messages and the engine's — newest at the bottom, following it
/// while scrolled to the bottom.
fn logPanel(self: *Application) void {
    defer ig.end();
    if (!ig.begin(layout.log, null, .{})) return;
    if (ig.button("Clear")) program_log.buffer.clear(self.runtime_ctx.io);
    ig.sameLine();
    _ = ig.checkbox("Debug", &self.log_show_debug);
    ig.separator();
    if (!ig.beginChild("##lines", .{ .x = 0, .y = 0 }, .{}, .{ .horizontal_scrollbar = true })) {
        ig.endChild();
        return;
    }
    defer ig.endChild();
    const following = ig.getScrollY() >= ig.getScrollMaxY();
    for (program_log.buffer.snapshot(self.runtime_ctx.io, &self.log_lines)) |*line| {
        const colour: ig.Vec4 = switch (line.level) {
            .err => .{ .x = 0.95, .y = 0.38, .z = 0.38, .w = 1 },
            .warn => .{ .x = 0.95, .y = 0.75, .z = 0.35, .w = 1 },
            .info => .{ .x = 0.85, .y = 0.85, .z = 0.85, .w = 1 },
            .debug => if (self.log_show_debug) .{ .x = 0.55, .y = 0.55, .z = 0.55, .w = 1 } else continue,
        };
        ig.pushStyleColorImVec4(.text, colour);
        ig.textUnformattedEx(line.text().ptr, line.text().ptr + line.text().len);
        ig.popStyleColor();
    }
    if (following) ig.setScrollHereY(1);
}

/// The answer to an action that would lose unsaved edits — closing the window, reverting the scene —
/// asked as a modal until the user gives one.
fn confirmDialog(self: *Application) !void {
    const action = self.confirm orelse return;
    const title = "Unsaved changes";
    if (!ig.isPopupOpen(title, .{})) ig.openPopup(title, .{});
    if (!ig.beginPopupModal(title, null, .{ .always_auto_resize = true, .no_saved_settings = true })) return;
    defer ig.endPopup();
    const scene_name = std.fs.path.basename(options.scene_path).ptr;
    switch (action) {
        .quit => {
            ig.text("Save the changes to %s before closing?", scene_name);
            ig.separator();
            if (ig.button("Save")) {
                try self.save();
                // A failed save keeps the editor open, with the reason in the status bar and the log.
                if (!self.history.dirty()) self.runtime_ctx.quit();
                self.closeConfirm();
            }
            ig.sameLine();
            if (ig.button("Don't save")) {
                self.runtime_ctx.quit();
                self.closeConfirm();
            }
        },
        .revert => {
            ig.text("Throw away the changes to %s and reload it?", scene_name);
            ig.separator();
            if (ig.button("Revert")) {
                try self.revert();
                self.closeConfirm();
            }
        },
    }
    ig.sameLine();
    if (ig.button("Cancel")) self.closeConfirm();
}

fn closeConfirm(self: *Application) void {
    self.confirm = null;
    ig.closeCurrentPopup();
}

fn statusBar(self: *Application) void {
    defer ig.end();
    if (!ig.internal.beginViewportSideBar("##status", ig.getMainViewport().?, .down, ig.getFrameHeight(), .{ .no_scrollbar = true, .no_saved_settings = true, .menu_bar = true })) return;
    if (!ig.beginMenuBar()) return;
    defer ig.endMenuBar();
    const modified: [*:0]const u8 = if (self.history.dirty()) " *" else "";
    ig.text("%s%s", std.fs.path.basename(options.scene_path).ptr, modified);
    ig.textDisabled("%d entities", @as(c_int, @intCast(self.scene.count())));
    if (self.play) |play| {
        ig.textColored(.{ .x = 0.93, .y = 0.33, .z = 0.33, .w = 1 }, "%s", @as([*:0]const u8, if (play.paused) "paused" else "playing"));
    }
    var text: [161]u8 = undefined;
    @memcpy(text[0..self.status.text().len], self.status.text());
    text[self.status.text().len] = 0;
    ig.textDisabled("%s", &text);
}

/// The settings file for the window layout, in the user's settings directory, which is made if it is
/// missing. `null` — with a warning — when there is none: the editor then works with the default layout
/// every run rather than writing somewhere arbitrary, like its working directory.
fn layoutFile(ctx: *RuntimeContext) ?[:0]u8 {
    const dir = engine.paths.userConfigDir(ctx.allocator, builtin.os.tag, ctx.environ, "egg-9") catch |err| {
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

fn hierarchyPanel(self: *Application) !void {
    defer ig.end();
    if (!ig.begin(layout.hierarchy, null, .{})) return;

    const allocator = self.runtime_ctx.allocator;
    if (ig.button("New")) {
        try self.selection.set(allocator, try self.scene.create(self.prng.random(), .{}));
    }
    ig.sameLine();
    ig.beginDisabled(self.selection.count() == 0);
    if (ig.button("Duplicate")) try self.duplicateSelection();
    ig.endDisabled();
    ig.sameLine();
    ig.beginDisabled(self.selection.count() == 0);
    if (ig.button("Delete")) self.deleteSelection();
    ig.endDisabled();
    ig.separator();

    const io = ig.getIO().?;

    for (self.scene.uuids()) |uuid| {
        var label: [96]u8 = undefined;
        // The name reads; the uuid after `##` keeps each row's ImGui id unique and stable. Unnamed
        // entities show their uuid.
        const name: ?[]const u8 = if (name_component) |c| (if (self.scene.get(uuid, c)) |n| n.text() else null) else null;
        const text = (if (name) |n|
            std.fmt.bufPrintSentinel(&label, "{s}##{f}", .{ n, uuid }, 0)
        else
            std.fmt.bufPrintSentinel(&label, "{f}", .{uuid}, 0)) catch continue;
        if (ig.selectableEx(text, self.selection.contains(uuid), .{}, .{ .x = 0, .y = 0 })) {
            // As in any list: Ctrl (Cmd on a Mac) toggles one, Shift selects the range from the last pick.
            if (io.key_ctrl or io.key_super) {
                try self.selection.toggle(allocator, uuid);
            } else if (io.key_shift) {
                try self.selection.selectRange(allocator, self.scene.uuids(), uuid);
            } else try self.selection.set(allocator, uuid);
        }
    }
}

/// The editor's shortcuts, all routed globally — so they work whichever panel has focus — and all
/// below a focused text field, which keeps its own Ctrl+C, Ctrl+Z and Delete. Editing ones are off
/// while the game plays, when the keys are the game's; the play keys and Save always work.
fn shortcuts(self: *Application) !void {
    const global: ig.InputFlags = .{ .route_global = true };
    const ctrl = @intFromEnum(ig.Key.mod_ctrl);
    const shift = @intFromEnum(ig.Key.mod_shift);
    if (ig.shortcut(@intFromEnum(ig.Key.f5), global)) self.togglePlay();
    if (ig.shortcut(@intFromEnum(ig.Key.f6), global)) self.togglePause();
    if (ig.shortcut(@intFromEnum(ig.Key.f10), global)) self.stepOnce();
    if (ig.shortcut(ctrl | @intFromEnum(ig.Key.s), global)) try self.save();
    if (self.play != null) return;
    // Nothing else while a field takes text: these are a text field's own keys — its undo, its
    // clipboard, its letters — and a focused field outranks a global route only if it is asked first.
    if (ig.getIO().?.want_text_input) return;
    if (ig.shortcut(ctrl | @intFromEnum(ig.Key.z), global)) try self.undo();
    if (ig.shortcut(ctrl | shift | @intFromEnum(ig.Key.z), global)) try self.redo();
    if (ig.shortcut(ctrl | @intFromEnum(ig.Key.y), global)) try self.redo();
    if (ig.shortcut(ctrl | @intFromEnum(ig.Key.c), global)) try self.copySelection();
    if (ig.shortcut(ctrl | @intFromEnum(ig.Key.x), global)) try self.cutSelection();
    if (ig.shortcut(ctrl | @intFromEnum(ig.Key.v), global)) try self.pasteClipboard();
    if (ig.shortcut(ctrl | @intFromEnum(ig.Key.d), global)) try self.duplicateSelection();
    if (ig.shortcut(ctrl | @intFromEnum(ig.Key.a), global)) try self.selectAll();
    if (ig.shortcut(@intFromEnum(ig.Key.delete), global) or ig.shortcut(@intFromEnum(ig.Key.backspace), global)) self.deleteSelection();
    if (ig.shortcut(@intFromEnum(ig.Key.f), global)) self.frameSelection();
    if (ig.shortcut(@intFromEnum(ig.Key.w), global)) self.gizmo_operation = .translate;
    if (ig.shortcut(@intFromEnum(ig.Key.e), global)) self.gizmo_operation = .rotate;
    if (ig.shortcut(@intFromEnum(ig.Key.r), global)) self.gizmo_operation = .scale;
    if (ig.shortcut(@intFromEnum(ig.Key.g), global)) self.show_grid = !self.show_grid;
    if (ig.shortcut(@intFromEnum(ig.Key.b), global)) self.brush.painting = !self.brush.painting;
}

/// Where a pasted or duplicated entity lands relative to its original: off to one side, so the copy
/// is seen rather than hidden exactly on top.
const copy_offset = math.Vec2f{ .x = 0.5, .y = -0.5 };

fn copySelection(self: *Application) !void {
    if (self.selection.count() == 0) return;
    const text = try clipboard.fragment(Scene, self.runtime_ctx.allocator, &self.scene, self.selection.uuids());
    defer self.runtime_ctx.allocator.free(text);
    self.runtime_ctx.windowSystem().setClipboardText(self.window, text);
    self.setStatus("copied {d} entities", .{self.selection.count()});
}

fn cutSelection(self: *Application) !void {
    try self.copySelection();
    self.deleteSelection();
}

fn pasteClipboard(self: *Application) !void {
    // Valid until the next clipboard call, so used before anything else touches it.
    const text = self.runtime_ctx.windowSystem().clipboardText(self.window) orelse return;
    try self.insertFragment(text, "pasted");
}

/// Copies of the selection beside it, without going through — or disturbing — the system clipboard.
fn duplicateSelection(self: *Application) !void {
    if (self.selection.count() == 0) return;
    const text = try clipboard.fragment(Scene, self.runtime_ctx.allocator, &self.scene, self.selection.uuids());
    defer self.runtime_ctx.allocator.free(text);
    try self.insertFragment(text, "duplicated");
}

/// Add a fragment's entities as copies, offset beside their originals, and select them.
fn insertFragment(self: *Application, text: []const u8, comptime verb: []const u8) !void {
    var diagnostics: engine.scene.Diagnostics = .{};
    const copies = clipboard.paste(Scene, &self.scene, self.prng.random(), text, &diagnostics) catch |err| {
        self.setStatus("cannot paste: {t} {f}", .{ err, diagnostics });
        return;
    };
    defer self.runtime_ctx.allocator.free(copies);
    for (copies) |uuid| if (self.scene.get(uuid, transform_component)) |transform| {
        transform.position.x += copy_offset.x;
        transform.position.y += copy_offset.y;
    };
    try self.selection.setMany(self.runtime_ctx.allocator, copies, false);
    self.setStatus(verb ++ " {d} entities", .{copies.len});
}

fn selectAll(self: *Application) !void {
    try self.selection.setMany(self.runtime_ctx.allocator, self.scene.uuids(), false);
}

/// Centre the view on the selection, and zoom out — within the zoom range — if it does not fit.
fn frameSelection(self: *Application) void {
    var bounds = math.AABB2f{ .min = .{ .x = std.math.inf(f32), .y = std.math.inf(f32) }, .max = .{ .x = -std.math.inf(f32), .y = -std.math.inf(f32) } };
    for (self.selection.uuids()) |uuid| {
        const corners = self.drawnCorners(uuid) orelse continue;
        for (corners) |corner| {
            bounds.min = .{ .x = @min(bounds.min.x, corner.x), .y = @min(bounds.min.y, corner.y) };
            bounds.max = .{ .x = @max(bounds.max.x, corner.x), .y = @max(bounds.max.y, corner.y) };
        }
    }
    if (bounds.min.x > bounds.max.x) return;
    var transform = self.camera.transform();
    transform.translation.x = (bounds.min.x + bounds.max.x) / 2;
    transform.translation.y = (bounds.min.y + bounds.max.y) / 2;
    self.camera.setTransform(transform);
    // Zoom out until the bounds fit with a margin; never in, which would lose the context around a
    // single small sprite.
    const extent = self.camera.visibleExtent(self.viewport.size);
    const needed = @max((bounds.max.x - bounds.min.x) / extent.width, (bounds.max.y - bounds.min.y) / extent.height) * 1.25;
    if (needed > 1) self.camera.zoomBy(1 / needed);
    if (self.camera_control.zoom_range) |range| self.camera.clampZoom(range[0], range[1]);
}

/// The world corners of what an entity draws: its sprite's quad, or the rectangle its tilemap covers.
fn drawnCorners(self: *Application, uuid: EntityUuid) ?[4]math.Vec2f {
    if (self.scene.has(uuid, transform_component) and self.scene.has(uuid, sprite_component)) {
        const quad = self.resolve(uuid) catch return null;
        return quad.transform.corners();
    }
    if (tilemap_component) |component| if (self.scene.get(uuid, component)) |tilemap| {
        const transform = self.scene.get(uuid, transform_component) orelse return null;
        const map = self.runtime_ctx.assets().tilemap(tilemap.map) orelse return null;
        return engine.tilemap.bounds(map, tilemap.*, transform.*).corners();
    };
    return null;
}

fn deleteSelection(self: *Application) void {
    for (self.selection.uuids()) |uuid| _ = self.scene.destroy(uuid);
    self.selection.clear();
}

fn inspectorPanel(self: *Application) void {
    defer ig.end();
    if (!ig.begin(layout.inspector, null, .{})) return;
    const primary = self.selection.primary orelse {
        ig.textDisabled("Nothing selected. Click a sprite, or pick one in the Hierarchy.");
        return;
    };
    if (!self.scene.contains(primary)) return;
    var text: [40]u8 = undefined;
    ig.textDisabled("%s", (std.fmt.bufPrintSentinel(&text, "{f}", .{primary}, 0) catch unreachable).ptr);
    if (self.selection.count() > 1) {
        ig.sameLine();
        ig.textDisabled("(%d selected)", @as(c_int, @intCast(self.selection.count())));
    }

    var widgets: Widgets = .{ .catalog = &self.catalog, .atlases = &self.atlases, .gui = self.gui, .filter = &self.sprite_filter, .brush = &self.brush, .tile_edits = &self.tile_edits };
    const inspector: imgui.inspector.Inspector(Widgets) = .{ .overrides = &widgets };

    // One header per component every selected entity has, showing the primary's. An edit is made to
    // the primary and carried to the others leaf by leaf (`copyChanged`), so dragging X moves each
    // along X and leaves its own Y. Closing a header removes the component from all of them.
    const info = @typeInfo(Components).@"struct";
    inline for (info.field_names, info.field_types) |name, T| {
        const component = @field(Scene.Component, name);
        if (self.selectionHas(component) == .all) {
            const value = self.scene.get(primary, component).?;
            ig.pushID(name);
            defer ig.popID();
            var keep = true;
            if (ig.collapsingHeaderBoolPtr(comptime imgui.inspector.title(name), &keep, .{ .default_open = true })) {
                const before = value.*;
                if (inspector.editFields(T, value)) {
                    for (self.selection.uuids()) |uuid| {
                        if (uuid.eql(primary)) continue;
                        imgui.inspector.copyChanged(T, &before, value, self.scene.get(uuid, component).?);
                    }
                }
            }
            if (!keep) for (self.selection.uuids()) |uuid| {
                _ = self.scene.remove(uuid, component);
            };
        }
    }

    ig.separator();
    // What some selected entity lacks; adding it gives each that lacks it the default.
    if (ig.beginCombo("##add", "Add component", .{})) {
        defer ig.endCombo();
        inline for (info.field_names, info.field_types) |name, T| {
            const component = @field(Scene.Component, name);
            if (self.selectionHas(component) != .all and ig.selectable(comptime imgui.inspector.title(name))) {
                for (self.selection.uuids()) |uuid| {
                    if (!self.scene.has(uuid, component)) self.scene.add(uuid, component, imgui.inspector.defaultValue(T)) catch unreachable;
                }
            }
        }
    }
    if (self.selection.count() > 1) {
        // Components only some of the selection has are not shown, so say so rather than let them seem
        // missing.
        var partial: usize = 0;
        inline for (info.field_names) |name| {
            if (self.selectionHas(@field(Scene.Component, name)) == .some) partial += 1;
        }
        if (partial > 0) ig.textDisabled("%d component(s) on only some of the selection are not shown.", @as(c_int, @intCast(partial)));
    }

    // A name the atlas lacks — from an older export, or typed into the file — would otherwise show only
    // as the sprite vanishing from the viewport.
    if (self.scene.has(primary, transform_component) and self.scene.has(primary, sprite_component)) {
        if (self.resolve(primary)) |_| {} else |err| {
            ig.textColored(.{ .x = 1, .y = 0.4, .z = 0.4, .w = 1 }, "cannot draw: %s", @errorName(err).ptr);
        }
    }
    if (tilemap_component) |component| if (self.scene.has(primary, component) and self.scene.has(primary, transform_component)) {
        if (self.tile_cache.get(primary)) |cache| if (cache.failure) |err| {
            ig.textColored(.{ .x = 1, .y = 0.4, .z = 0.4, .w = 1 }, "cannot draw tilemap: %s", @errorName(err).ptr);
        };
    };
}

/// Whether every selected entity has `component`, some do, or none.
fn selectionHas(self: *Application, comptime component: Scene.Component) enum { all, some, none } {
    var with: usize = 0;
    for (self.selection.uuids()) |uuid| {
        if (self.scene.has(uuid, component)) with += 1;
    }
    if (with == 0) return .none;
    return if (with == self.selection.count()) .all else .some;
}

/// The selection outline and collider shapes, drawn by ImGui over the viewport's image.
fn drawOverlay(self: *Application, draw_list: *ig.DrawList, uuid: EntityUuid, quad: engine.Renderer2D.Quad) void {
    const selected = self.selection.contains(uuid);
    if (selected) self.outline(draw_list, quad.transform.corners(), theme.selection, self.outlineWidth(uuid));
    if (!self.show_colliders) return;
    const component = body_component orelse return;
    const body = self.scene.get(uuid, component) orelse return;
    // Where the game puts the body: at the entity's transform, scaled and turned with it.
    const transform = self.scene.get(uuid, transform_component).?;
    const placed = engine.physics.Placed.place(body.collider.scaled(transform.scale), transform.xy(), transform.rotation);
    const colour: u32 = if (selected) theme.collider_selected else theme.collider;
    switch (placed) {
        .circle => |circle| {
            const centre = self.toScreen(circle.center);
            const edge = self.toScreen(.{ .x = circle.center.x + circle.radius, .y = circle.center.y });
            draw_list.addCircleEx(centre, @abs(edge.x - centre.x), colour, 0, 1.5);
        },
        .box => |box| self.outline(draw_list, box.corners(), colour, 1.5),
    }
}

/// A tilemap's selection outline and its colliders — the bodies the game makes, from the same
/// `engine.tilemap.bodies`, so a plank is outlined where it collides.
fn drawTilemapOverlay(self: *Application, draw_list: *ig.DrawList, uuid: EntityUuid) void {
    const component = self.scene.get(uuid, tilemap_component.?).?.*;
    const transform = self.scene.get(uuid, transform_component).?.*;
    const map = self.runtime_ctx.assets().tilemap(component.map) orelse return;
    const selected = self.selection.contains(uuid);
    if (selected) self.outline(draw_list, engine.tilemap.bounds(map, component, transform).corners(), theme.selection, self.outlineWidth(uuid));
    if (!self.show_colliders) return;
    const bodies = engine.tilemap.bodies(self.runtime_ctx.allocator, map, component, transform) catch return;
    defer self.runtime_ctx.allocator.free(bodies);
    const colour: u32 = if (selected) theme.collider_selected else theme.collider;
    for (bodies) |body| {
        const placed = engine.physics.Placed.place(body.desc.collider.scaled(transform.scale), body.position, transform.rotation);
        self.outline(draw_list, placed.box.corners(), colour, 1.5);
    }
}

/// The primary selection's outline is the heavier one: it is what the inspector shows.
fn outlineWidth(self: *const Application, uuid: EntityUuid) f32 {
    return if (self.selection.primary) |primary| (if (primary.eql(uuid)) 2.5 else 1.5) else 1.5;
}

/// A closed outline through four world-space corners.
fn outline(self: *Application, draw_list: *ig.DrawList, corners: [4]math.Vec2f, colour: u32, thickness: f32) void {
    draw_list.addQuadEx(self.toScreen(corners[0]), self.toScreen(corners[1]), self.toScreen(corners[2]), self.toScreen(corners[3]), colour, thickness);
}

/// A tilemap entity's quads, from the cache or rebuilt if its component or transform changed since.
/// A failure is cached too, with no quads, so it is reported once rather than every frame.
fn tiles(self: *Application, uuid: EntityUuid) !*TileCache {
    const allocator = self.runtime_ctx.allocator;
    const component = self.scene.get(uuid, tilemap_component.?).?.*;
    const transform = self.scene.get(uuid, transform_component).?.*;
    const revision = self.tile_edits.revision(component.map);
    const entry = try self.tile_cache.getOrPut(allocator, uuid);
    if (entry.found_existing) {
        const same = std.meta.eql(entry.value_ptr.component, component) and std.meta.eql(entry.value_ptr.transform, transform);
        if (same and entry.value_ptr.revision == revision) return entry.value_ptr;
        allocator.free(entry.value_ptr.quads);
    }
    entry.value_ptr.* = .{ .component = component, .transform = transform, .revision = revision, .quads = &.{}, .failure = null };
    entry.value_ptr.quads = self.buildTiles(component, transform) catch |err| {
        entry.value_ptr.failure = err;
        return entry.value_ptr;
    };
    return entry.value_ptr;
}

fn buildTiles(self: *Application, component: engine.Tilemap, transform: engine.scene.Transform) ![]engine.Renderer2D.Quad {
    const map = try self.tilemaps.load(component.map);
    // The first time a map is drawn, its source replaces the loaded artifact: what is shown, painted
    // and saved is the committed file, whatever the last build made of it.
    if (!self.tile_edits.known(component.map)) {
        self.seedTiles(component.map);
        self.syncTiles();
    }
    return engine.tilemap.buildQuads(config, self.runtime_ctx.allocator, &self.atlases, map, component, transform, game.world_per_pixel);
}

/// Read `handle`'s source into `tile_edits`. A map whose source cannot be read is drawn from its
/// artifact and cannot be painted, with a warning saying why.
fn seedTiles(self: *Application, handle: engine.asset.TilemapHandle) void {
    self.readTiles(handle) catch |err| {
        log.warn("tilemap {f}: cannot read its source ({t}); it is drawn as built and cannot be painted", .{ handle, err });
        self.tile_edits.markUnreadable(handle) catch {};
    };
}

fn readTiles(self: *Application, handle: engine.asset.TilemapHandle) !void {
    const allocator = self.runtime_ctx.allocator;
    const entry = Catalog.find(Catalog.Tilemap, self.catalog.tilemaps, handle) orelse return error.NotInRegistry;
    const path = try std.fs.path.join(allocator, &.{ std.fs.path.dirname(options.registry_path) orelse ".", entry.source_path });
    defer allocator.free(path);
    const bytes = try std.Io.Dir.cwd().readFileAlloc(self.runtime_ctx.io, path, allocator, .limited(16 << 20));
    defer allocator.free(bytes);
    try self.tile_edits.seed(handle, path, bytes);
}

/// Hand every map changed since — painted, undone, re-read — to the asset manager, so the viewport,
/// the outlines and a playing game all see it.
fn syncTiles(self: *Application) void {
    var it = self.tile_edits.maps.iterator();
    while (it.next()) |entry| {
        const map = entry.value_ptr.* orelse continue;
        if (!map.stale) continue;
        const current = map.current();
        self.runtime_ctx.assets().replaceTilemap(entry.key_ptr.*, &current) catch |err| {
            log.err("tilemap {f}: {t}", .{ entry.key_ptr.*, err });
            continue;
        };
        map.stale = false;
    }
}

/// World to ImGui's coordinates: through the camera to the target's pixels, then through the image.
fn toScreen(self: *Application, world: math.Vec2f) ig.Vec2 {
    const point = self.viewport.screenAt(self.camera.worldToScreen(world, self.viewport.size));
    return .{ .x = point.x, .y = point.y };
}

/// A left press in the viewport: released where it started, it picks — plain, Shift to add, Ctrl or
/// Cmd to toggle; dragged, it draws a box that selects everything whose centre it holds — Shift, Ctrl
/// or Cmd to add to what was selected.
fn selectInput(self: *Application, mouse: math.Vec2f) void {
    const io = ig.getIO().?;
    const allocator = self.runtime_ctx.allocator;
    // A click on a handle is the gizmo's.
    if (self.viewport.hovered and ig.isMouseClicked(.left) and !imgui.gizmo.isOver() and !imgui.gizmo.isUsing()) self.select_drag = .{ .start = mouse };
    const drag = if (self.select_drag) |*drag| drag else return;
    if (ig.isMouseDragging(.left, -1)) drag.boxing = true;
    if (drag.boxing) {
        const draw_list = ig.getWindowDrawList().?;
        const min = ig.Vec2{ .x = @min(drag.start.x, mouse.x), .y = @min(drag.start.y, mouse.y) };
        const max = ig.Vec2{ .x = @max(drag.start.x, mouse.x), .y = @max(drag.start.y, mouse.y) };
        draw_list.addRectFilled(min, max, theme.selection & 0x30FFFFFF);
        draw_list.addRect(min, max, theme.selection);
    }
    if (!ig.isMouseReleased(.left)) return;
    defer self.select_drag = null;
    const modified = io.key_ctrl or io.key_super or io.key_shift;
    if (drag.boxing) {
        const boxed = self.inBox(drag.start, mouse) catch return;
        defer allocator.free(boxed);
        self.selection.setMany(allocator, boxed, modified) catch {};
        return;
    }
    const hit = self.pick(drag.start) orelse {
        if (!modified) self.selection.clear();
        return;
    };
    (if (io.key_ctrl or io.key_super)
        self.selection.toggle(allocator, hit)
    else if (io.key_shift)
        self.selection.add(allocator, hit)
    else
        self.selection.set(allocator, hit)) catch {};
}

/// Every entity whose centre — on screen, as drawn — lies in the box between two points of ImGui's
/// coordinates. Caller owns the slice.
fn inBox(self: *Application, a: math.Vec2f, b: math.Vec2f) ![]EntityUuid {
    const min = math.Vec2f{ .x = @min(a.x, b.x), .y = @min(a.y, b.y) };
    const max = math.Vec2f{ .x = @max(a.x, b.x), .y = @max(a.y, b.y) };
    var found: std.ArrayList(EntityUuid) = .empty;
    errdefer found.deinit(self.runtime_ctx.allocator);
    var drawn = self.scene.query(&.{ transform_component, sprite_component });
    while (drawn.next()) |item| {
        const quad = self.resolve(item.uuid) catch continue;
        if (insideBox(self.toScreen(.{ .x = quad.transform.translation.x, .y = quad.transform.translation.y }), min, max)) try found.append(self.runtime_ctx.allocator, item.uuid);
    }
    if (tilemap_component) |component| {
        var maps = self.scene.query(&.{ transform_component, component });
        while (maps.next()) |item| {
            const map = self.runtime_ctx.assets().tilemap(item.tilemap.map) orelse continue;
            const centre = engine.tilemap.bounds(map, item.tilemap.*, item.transform.*).translation;
            if (insideBox(self.toScreen(.{ .x = centre.x, .y = centre.y }), min, max)) try found.append(self.runtime_ctx.allocator, item.uuid);
        }
    }
    return found.toOwnedSlice(self.runtime_ctx.allocator);
}

fn insideBox(point: ig.Vec2, min: math.Vec2f, max: math.Vec2f) bool {
    return point.x >= min.x and point.x <= max.x and point.y >= min.y and point.y <= max.y;
}

/// The nearest entity under a point in ImGui's coordinates, or `null` over empty space.
///
/// Nearest is smallest `z`: the renderer draws farthest first, so the smallest `z` is what is on top
/// where the click landed. Tested against the sprite's drawn rectangle, not its collider — every
/// entity is drawn, not every one collides.
fn pick(self: *Application, cursor: math.Vec2f) ?EntityUuid {
    const world = self.camera.screenToWorld(self.viewport.pixelAt(cursor), self.viewport.size);

    var best: ?EntityUuid = null;
    var best_z = std.math.inf(f32);
    var drawn = self.scene.query(&.{ transform_component, sprite_component });
    while (drawn.next()) |item| {
        const uuid = item.uuid;
        const quad = self.resolve(uuid) catch continue;
        const t = quad.transform;
        const bounds: engine.physics.Collider = .{ .shape = .{ .box = .{ .half_extents = .{ .x = @abs(t.scale.x) * 0.5, .y = @abs(t.scale.y) * 0.5 } } } };
        if (!engine.physics.Placed.place(bounds, .{ .x = t.translation.x, .y = t.translation.y }, t.rotation).containsPoint(world)) continue;
        if (t.translation.z < best_z) {
            best_z = t.translation.z;
            best = uuid;
        }
    }
    // A tilemap is picked anywhere inside the rectangle it covers, empty cells included: it is one
    // entity, and selecting it by its gaps would be a game of finding a tile.
    if (tilemap_component) |component| {
        var maps = self.scene.query(&.{ transform_component, component });
        while (maps.next()) |item| {
            const map = self.runtime_ctx.assets().tilemap(item.tilemap.map) orelse continue;
            const t = engine.tilemap.bounds(map, item.tilemap.*, item.transform.*);
            const bounds: engine.physics.Collider = .{ .shape = .{ .box = .{ .half_extents = .{ .x = @abs(t.scale.x) * 0.5, .y = @abs(t.scale.y) * 0.5 } } } };
            if (!engine.physics.Placed.place(bounds, .{ .x = t.translation.x, .y = t.translation.y }, t.rotation).containsPoint(world)) continue;
            if (t.translation.z < best_z) {
                best_z = t.translation.z;
                best = item.uuid;
            }
        }
    }
    return best;
}

/// The entity's sprite as the game draws it. The entity must have a transform and a sprite.
fn resolve(self: *Application, uuid: EntityUuid) !engine.Renderer2D.Quad {
    const transform = self.scene.get(uuid, transform_component).?.*;
    const sprite = self.scene.get(uuid, sprite_component).?.*;
    return self.atlases.resolve(sprite.ref, sprite.placement(transform, game.world_per_pixel));
}

fn undo(self: *Application) !void {
    try self.endStroke();
    try self.history.undo(&self.scene, &self.tile_edits);
    self.selection.prune(&self.scene);
    self.syncTiles();
}

fn redo(self: *Application) !void {
    try self.endStroke();
    try self.history.redo(&self.scene, &self.tile_edits);
    self.selection.prune(&self.scene);
    self.syncTiles();
}

fn save(self: *Application) !void {
    // An edit still in progress is part of what is saved, and of the save point.
    try self.history.commit(&self.scene);
    var out: std.Io.Writer.Allocating = .init(self.runtime_ctx.allocator);
    defer out.deinit();
    var diagnostics: engine.scene.Diagnostics = .{};
    self.scene.save(&out.writer, &diagnostics) catch |err| {
        self.setStatus("save failed: {t} {f}", .{ err, diagnostics });
        return;
    };
    std.Io.Dir.cwd().writeFile(self.runtime_ctx.io, .{ .sub_path = options.scene_path, .data = out.written() }) catch |err| {
        self.setStatus("save failed: {t}", .{err});
        return;
    };
    // Every painted map to its source, which the next build turns into the artifact the game ships.
    var maps_saved: usize = 0;
    for (self.tile_edits.maps.values()) |held| {
        const map = held orelse continue;
        if (!map.modified()) continue;
        var map_out: std.Io.Writer.Allocating = .init(self.runtime_ctx.allocator);
        defer map_out.deinit();
        try map.current().write(&map_out.writer);
        std.Io.Dir.cwd().writeFile(self.runtime_ctx.io, .{ .sub_path = map.source_path, .data = map_out.written() }) catch |err| {
            self.setStatus("save failed: {s}: {t}", .{ map.source_path, err });
            return;
        };
        map.markSaved();
        maps_saved += 1;
    }
    self.history.markSaved();
    self.setStatus("saved {d} entities and {d} tilemaps", .{ self.scene.count(), maps_saved });
}

fn revert(self: *Application) !void {
    const reloaded = readScene(self.runtime_ctx.allocator, self.runtime_ctx.io) catch |err| {
        self.setStatus("revert failed: {t}", .{err});
        return;
    };
    self.scene.deinit();
    self.scene = reloaded;
    self.selection.prune(&self.scene);
    // The painted maps back to their sources, too: a revert is of everything unsaved.
    try self.endStroke();
    for (self.tile_edits.maps.keys()) |handle| self.seedTiles(handle);
    self.syncTiles();
    // A scene reloaded from disk starts a history of its own: undoing into the discarded edits would
    // apply them to a scene they were not made against.
    self.history.reset();
    self.setStatus("reverted to {s}", .{options.scene_path});
}

/// The scene *source* file, not its built artifact: the editor edits what is committed, and the next
/// `zig build` turns it into the artifact the game loads.
/// The game's registry as a catalog, or an empty one — with a warning, since the editor still edits
/// without names, showing uuids where they would be.
fn readCatalog(allocator: std.mem.Allocator, io: std.Io) Catalog {
    const bytes = std.Io.Dir.cwd().readFileAlloc(io, options.registry_path, allocator, .limited(4 << 20)) catch |err| {
        log.warn("{s}: {t}; assets are shown by uuid", .{ options.registry_path, err });
        return .empty(allocator);
    };
    defer allocator.free(bytes);
    return Catalog.parse(allocator, bytes) catch |err| {
        log.warn("{s}: {t}; assets are shown by uuid", .{ options.registry_path, err });
        return .empty(allocator);
    };
}

fn readScene(allocator: std.mem.Allocator, io: std.Io) !Scene {
    const bytes = try std.Io.Dir.cwd().readFileAlloc(io, options.scene_path, allocator, .limited(16 << 20));
    defer allocator.free(bytes);
    var diagnostics: engine.scene.Diagnostics = .{};
    return Scene.parse(allocator, bytes, &diagnostics) catch |err| {
        log.err("{s}: {t} {f}", .{ options.scene_path, err, diagnostics });
        return err;
    };
}

/// The status bar's message, and a line in the log, so the history is there to scroll back through.
fn setStatus(self: *Application, comptime format: []const u8, args: anytype) void {
    var buffer: [160]u8 = undefined;
    const text = std.fmt.bufPrint(&buffer, format, args) catch buffer[0..];
    self.status.set(text) catch {};
    log.info("{s}", .{text});
}

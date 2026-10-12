const std = @import("std");
const engine = @import("egg-9");
const imgui = @import("imgui_integration");
const game = @import("game");
const options = @import("editor_options");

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
const transform_component = componentOfType(engine.scene.Transform) orelse
    @compileError("the game's Components need an engine.scene.Transform component");
const sprite_component = componentOfType(engine.Sprite) orelse
    @compileError("the game's Components need an engine.Sprite component");
const body_component = componentOfType(engine.physics.BodyDesc);
const name_component = componentOfType(engine.scene.Name);
const tilemap_component = componentOfType(engine.Tilemap);

fn componentOfType(comptime T: type) ?Scene.Component {
    const info = @typeInfo(Components).@"struct";
    for (info.field_names, info.field_types) |name, FieldType| {
        if (FieldType == T) return @field(Scene.Component, name);
    }
    return null;
}

runtime_ctx: RuntimeContext,
/// The window, its surface and the renderer presenting into it, all owned here. ImGui draws to the
/// same surface after the renderer.
window: engine.WindowSystem.WindowHandle,
surface: engine.Gpu.SurfaceHandle,
renderer: engine.Renderer2D,
gui: *imgui.Gui,
camera: engine.camera.Orthographic,
camera_control: engine.camera.PanZoom,
atlases: engine.AtlasSet(config),
/// The scene being edited — the single source of truth. Every frame redraws from it, so an edit in
/// the inspector is on screen the same frame with nothing to keep in step.
scene: Scene,
selected: ?EntityUuid = null,
/// Edited since the last save or load.
dirty: bool = false,
prng: std.Random.DefaultPrng,
/// The last update's step, for ImGui's frame timing.
dt: f32 = 1.0 / 60.0,
status: engine.BoundedString(160) = .{},
show_colliders: bool = true,
/// Each tilemap entity's quads, rebuilt only when its component or transform changes — so a bad
/// sprite name in a tileset is logged once, not every frame.
tile_cache: std.AutoHashMapUnmanaged(EntityUuid, TileCache) = .empty,
/// Tilemaps this editor loaded, unloaded in `onDeinit`.
loaded_tilemaps: std.ArrayList(engine.asset.TilemapHandle) = .empty,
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

/// The game playing the scene, and what it reads.
const Play = struct {
    game: Game,
    /// The game's own input: the runtime's events less those ImGui keeps (`Gui.captures`), so keys
    /// typed into the inspector never reach it. Its edges are cleared at the end of every `onUpdate`.
    input: engine.InputState = .{},
    /// The editor decides when to call `update`, so pausing is not calling it.
    paused: bool = false,
    /// While paused, call `update` exactly once more.
    step: bool = false,
};

const TileCache = struct {
    component: engine.Tilemap,
    transform: engine.scene.Transform,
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

    // Drawn over the scene on the same surface: `renderer.render` first, then this.
    const gui = try imgui.Gui.create(ctx.allocator, .{
        .window_system = ctx.windowSystem(),
        .window = window,
        .gpu = ctx.gpu(),
        .output = .{ .surface = surface },
    });
    errdefer gui.destroy();

    var atlases: engine.AtlasSet(config) = .init(ctx.allocator, ctx.assets());
    errdefer atlases.deinit();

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
        // The game's starting scale, with room to zoom out over a whole level and in on one sprite.
        .camera = .init(.{ .projection = .{ .fixed_scale = game.pixels_per_unit } }),
        .camera_control = .{ .pan_speed = 8, .zoom_range = .{ game.pixels_per_unit / 8, game.pixels_per_unit * 8 } },
        .atlases = atlases,
        .scene = scene,
        .prng = .init(std.mem.readInt(u64, &seed, .little)),
    };
    app.setStatus("opened {s}", .{options.scene_path});
    return app;
}

pub fn onDeinit(self: *Application) void {
    // The game first: its renderer presents to the surface destroyed below.
    if (self.play) |*play| play.game.deinit();
    var cached = self.tile_cache.valueIterator();
    while (cached.next()) |entry| self.runtime_ctx.allocator.free(entry.quads);
    self.tile_cache.deinit(self.runtime_ctx.allocator);
    for (self.loaded_tilemaps.items) |handle| self.runtime_ctx.assets().unload(.{ .tilemap = handle });
    self.loaded_tilemaps.deinit(self.runtime_ctx.allocator);
    self.scene.deinit();
    self.atlases.deinit();
    self.gui.destroy();
    self.renderer.deinit();
    self.runtime_ctx.present().destroySurface(self.surface);
    self.runtime_ctx.windowSystem().destroyWindow(self.window);
}

pub fn onUpdate(self: *Application, time_step: std.Io.Duration) !void {
    self.dt = engine.time.seconds(time_step);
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
            const request = play.game.update(play.input.input(), time_step, self.framebufferSize()) catch |err| {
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
        return;
    }

    // The camera keys and wheel belong to ImGui while it is using them — typing "w" into a field must
    // not pan the view.
    if (!self.gui.wantsKeyboard() and !self.gui.wantsMouse()) {
        self.camera_control.update(&self.camera, self.runtime_ctx.input(), self.dt);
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

/// What the game is handed: the scene written out and read back, as a standalone run would load it
/// after a save. Not a copy of the scene in memory, which walks in the order entities were added here
/// — new ones last — where a loaded file walks in uuid order; the game's live entities inherit that
/// order, and it breaks depth ties, so two sprites at one depth would swap between play and the game.
/// A scene that cannot be saved cannot be played either, and says why.
fn playableScene(self: *Application) !Scene {
    const allocator = self.runtime_ctx.allocator;
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    var diagnostics: engine.scene.Diagnostics = .{};
    self.scene.save(&out.writer, &diagnostics) catch |err| {
        self.setStatus("cannot play: {t} {f}", .{ err, diagnostics });
        return err;
    };
    return Scene.parse(allocator, out.written(), &diagnostics) catch |err| {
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
    // While playing, everything ImGui does not keep is the game's too. The game draws to the whole
    // surface, so a cursor position means the same to it as to the window.
    if (self.play) |*play| {
        if (!self.gui.captures(event)) play.input.apply(event);
    }
    switch (event) {
        // The surface's half of a resize; the renderer follows its output by itself.
        .window_resized => |resized| if (resized.window.eql(self.window)) try self.runtime_ctx.gpu().resizeSurface(self.surface, resized.size),
        .window_quit => self.runtime_ctx.quit(),
        .mouse_button => |button| {
            // Clicks are the game's while it plays.
            if (self.play == null and button.button == .left and button.action == .press and !self.gui.wantsMouse()) {
                self.pick(self.runtime_ctx.input().cursorPosition());
            }
        },
        else => {},
    }
}

/// The window's size in pixels: what the scene is rendered at, and what the camera's screen and world
/// conversions take. A window that cannot report it reads as empty, so nothing is picked.
fn framebufferSize(self: *Application) math.Size2Du {
    return self.runtime_ctx.windowSystem().framebufferSize(self.window) catch .{ .width = 0, .height = 0 };
}

pub fn onRender(self: *Application, frame: engine.Frame) !void {
    try self.gui.newFrame(self.dt);
    // Passthrough, so the central area shows the scene behind the docked panels.
    _ = ig.dockSpaceOverViewportEx(0, ig.getMainViewport(), .{ .passthru_central_node = true }, null);

    try self.menuBar();
    // Starting play hands the game the keyboard. `EndMainMenuBar` re-focuses the topmost panel, and
    // with keyboard navigation on, a focused panel keeps every key (`src/imgui/CLAUDE.md`) — so without
    // this the game would get none until the user clicked the scene.
    if (self.pending) |transition| if (transition == .play) ig.setWindowFocusStr(null);
    try self.entityPanel();
    self.inspectorPanel();
    self.statusPanel();
    if (self.show_demo) ig.showDemoWindow(&self.show_demo);

    if (self.play) |*play| {
        // The game draws itself, through its own camera, to the area behind the panels. The authored
        // scene and its overlays wait until play stops.
        play.game.render(frame, .{ .surface = self.surface }) catch |err| {
            log.err("game render failed: {t}", .{err});
            self.setStatus("stopping: the game's render failed ({t})", .{err});
            self.pending = .stop;
        };
        try self.gui.render(frame);
        return;
    }

    // The scene, redrawn from the authored data every frame.
    var drawn = self.scene.query(&.{ transform_component, sprite_component });
    while (drawn.next()) |item| {
        const quad = self.resolve(item.uuid) catch continue;
        try self.renderer.draw(quad);
        self.drawOverlay(item.uuid, quad);
    }
    if (tilemap_component) |component| {
        var maps = self.scene.query(&.{ transform_component, component });
        while (maps.next()) |item| {
            const cache = try self.tiles(item.uuid);
            for (cache.quads) |quad| try self.renderer.draw(quad);
            self.drawTilemapOverlay(item.uuid);
        }
    }

    try self.renderer.render(frame, self.camera, .{ .surface = self.surface });
    try self.gui.render(frame);
}

fn menuBar(self: *Application) !void {
    if (ig.shortcut(@intFromEnum(ig.Key.mod_ctrl) | @intFromEnum(ig.Key.s), .{})) try self.save();
    // Routed globally, so they work while the game has the keyboard and no panel is focused.
    if (ig.shortcut(@intFromEnum(ig.Key.f5), .{ .route_global = true })) self.togglePlay();
    if (ig.shortcut(@intFromEnum(ig.Key.f6), .{ .route_global = true })) self.togglePause();
    if (ig.shortcut(@intFromEnum(ig.Key.f10), .{ .route_global = true })) self.stepOnce();
    if (!ig.beginMainMenuBar()) return;
    defer ig.endMainMenuBar();
    if (ig.beginMenu("File")) {
        defer ig.endMenu();
        if (ig.menuItemEx("Save", "Ctrl+S", false, true)) try self.save();
        if (ig.menuItemEx("Revert", null, false, self.dirty)) try self.revert();
    }
    if (ig.beginMenu("View")) {
        defer ig.endMenu();
        _ = ig.menuItemBoolPtr("Colliders", null, &self.show_colliders, true);
        _ = ig.menuItemBoolPtr("ImGui demo", null, &self.show_demo, true);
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

fn entityPanel(self: *Application) !void {
    defer ig.end();
    if (!ig.begin("Entities", null, .{})) return;

    // New entities start as a copy of the selection — the only way to get a valid `SpriteRef` without
    // an asset browser — or of the first entity when nothing is selected.
    const template: ?Entity = if (self.selected) |uuid| self.scene.entity(uuid) else if (self.scene.count() > 0) self.scene.entity(self.scene.uuids()[0]) else null;
    ig.beginDisabled(template == null);
    if (ig.button("Duplicate")) {
        var copy = template.?;
        // Offset so the copy is visible rather than exactly on top of its source.
        if (@field(copy, @tagName(transform_component))) |*transform| {
            transform.position.x += 0.1;
            transform.position.y -= 0.1;
        }
        self.selected = try self.scene.create(self.prng.random(), copy);
        self.markDirty();
    }
    ig.endDisabled();
    ig.sameLine();
    if (ig.button("New")) {
        self.selected = try self.scene.create(self.prng.random(), .{});
        self.markDirty();
    }
    ig.sameLine();
    ig.beginDisabled(self.selected == null);
    if (ig.button("Delete")) {
        _ = self.scene.destroy(self.selected.?);
        self.selected = null;
        self.markDirty();
    }
    ig.endDisabled();
    ig.separator();

    for (self.scene.uuids()) |uuid| {
        var label: [96]u8 = undefined;
        // The name reads; the uuid after `##` keeps each row's ImGui id unique and stable. Unnamed
        // entities show their uuid.
        const name: ?[]const u8 = if (name_component) |c| (if (self.scene.get(uuid, c)) |n| n.text() else null) else null;
        const text = (if (name) |n|
            std.fmt.bufPrintSentinel(&label, "{s}##{f}", .{ n, uuid }, 0)
        else
            std.fmt.bufPrintSentinel(&label, "{f}", .{uuid}, 0)) catch continue;
        const is_selected = if (self.selected) |s| s.eql(uuid) else false;
        if (ig.selectableEx(text, is_selected, .{}, .{ .x = 0, .y = 0 })) self.selected = uuid;
    }
}

fn inspectorPanel(self: *Application) void {
    defer ig.end();
    if (!ig.begin("Inspector", null, .{})) return;
    const uuid = self.selected orelse {
        ig.textDisabled("Nothing selected. Click a sprite, or pick one under Entities.");
        return;
    };
    if (!self.scene.contains(uuid)) return;
    var text: [40]u8 = undefined;
    ig.textDisabled("%s", (std.fmt.bufPrintSentinel(&text, "{f}", .{uuid}, 0) catch unreachable).ptr);

    // One header per component the entity has, each edited by reflection; closing a header removes
    // the component.
    const info = @typeInfo(Components).@"struct";
    inline for (info.field_names, info.field_types) |name, T| {
        const component = @field(Scene.Component, name);
        if (self.scene.get(uuid, component)) |value| {
            ig.pushID(name);
            defer ig.popID();
            var keep = true;
            if (ig.collapsingHeaderBoolPtr(name, &keep, .{ .default_open = true })) {
                if (imgui.inspector.editFields(T, value)) self.markDirty();
            }
            if (!keep) {
                _ = self.scene.remove(uuid, component);
                self.markDirty();
            }
        }
    }

    ig.separator();
    if (ig.beginCombo("##add", "Add component", .{})) {
        defer ig.endCombo();
        inline for (info.field_names, info.field_types) |name, T| {
            const component = @field(Scene.Component, name);
            if (!self.scene.has(uuid, component) and ig.selectable(name)) {
                self.scene.add(uuid, component, imgui.inspector.defaultValue(T)) catch unreachable;
                self.markDirty();
            }
        }
    }

    // A typo in a sprite name is the likely edit mistake, and the viewport alone would only show the
    // sprite vanishing.
    if (self.scene.has(uuid, transform_component) and self.scene.has(uuid, sprite_component)) {
        if (self.resolve(uuid)) |_| {} else |err| {
            ig.textColored(.{ .x = 1, .y = 0.4, .z = 0.4, .w = 1 }, "cannot draw: %s", @errorName(err).ptr);
        }
    }
    if (tilemap_component) |component| if (self.scene.has(uuid, component) and self.scene.has(uuid, transform_component)) {
        if (self.tile_cache.get(uuid)) |cache| if (cache.failure) |err| {
            ig.textColored(.{ .x = 1, .y = 0.4, .z = 0.4, .w = 1 }, "cannot draw tilemap: %s", @errorName(err).ptr);
        };
    };
}

fn statusPanel(self: *Application) void {
    defer ig.end();
    if (!ig.begin("Status", null, .{})) return;
    const modified: [*:0]const u8 = if (self.dirty) " (modified)" else "";
    ig.text("%s%s", options.scene_path.ptr, modified);
    if (self.play) |play| {
        const state: [*:0]const u8 = if (play.paused) "Paused - F6 resumes, F10 steps, F5 stops" else "Playing - Esc or F5 stops, F6 pauses";
        ig.textColored(.{ .x = 0.4, .y = 1, .z = 0.4, .w = 1 }, "%s", state);
    }
    var text: [161]u8 = undefined;
    @memcpy(text[0..self.status.text().len], self.status.text());
    text[self.status.text().len] = 0;
    ig.textDisabled("%s", &text);
}

/// The selection outline and collider shapes, drawn by ImGui in screen space over the scene.
fn drawOverlay(self: *Application, uuid: EntityUuid, quad: engine.Renderer2D.Quad) void {
    const draw_list = ig.getBackgroundDrawListEx(ig.getMainViewport()).?;
    const selected = if (self.selected) |s| s.eql(uuid) else false;
    if (selected) {
        const corners = self.quadCorners(quad.transform);
        draw_list.addQuadEx(corners[0], corners[1], corners[2], corners[3], 0xFF00D0FF, 2);
    }
    if (!self.show_colliders) return;
    const component = body_component orelse return;
    const body = self.scene.get(uuid, component) orelse return;
    // Where the game puts the body: at the entity's transform, turned with it.
    const transform = self.scene.get(uuid, transform_component).?;
    const placed = engine.physics.Placed.place(body.collider.scaled(transform.scale), transform.xy(), transform.rotation);
    const colour: u32 = if (selected) 0xFF60FF60 else 0x9060FF60;
    switch (placed) {
        .circle => |circle| {
            const centre = self.toScreen(circle.center);
            const edge = self.toScreen(.{ .x = circle.center.x + circle.radius, .y = circle.center.y });
            draw_list.addCircleEx(centre, @abs(edge.x - centre.x), colour, 0, 1.5);
        },
        .box => |box| {
            var corners: [4]ig.Vec2 = undefined;
            const signs = [4][2]f32{ .{ -1, -1 }, .{ 1, -1 }, .{ 1, 1 }, .{ -1, 1 } };
            for (&corners, signs) |*corner, sign| {
                corner.* = self.toScreen(.{
                    .x = box.center.x + box.axes[0].x * box.half_extents.x * sign[0] + box.axes[1].x * box.half_extents.y * sign[1],
                    .y = box.center.y + box.axes[0].y * box.half_extents.x * sign[0] + box.axes[1].y * box.half_extents.y * sign[1],
                });
            }
            draw_list.addQuadEx(corners[0], corners[1], corners[2], corners[3], colour, 1.5);
        },
    }
}

/// A tilemap's selection outline and its merged collider rectangles.
fn drawTilemapOverlay(self: *Application, uuid: EntityUuid) void {
    const component = self.scene.get(uuid, tilemap_component.?).?.*;
    const transform = self.scene.get(uuid, transform_component).?.*;
    const map = self.runtime_ctx.assets().tilemap(component.map) orelse return;
    const draw_list = ig.getBackgroundDrawListEx(ig.getMainViewport()).?;
    const selected = if (self.selected) |s| s.eql(uuid) else false;
    if (selected) {
        const corners = self.quadCorners(tilemapBounds(map, component, transform));
        draw_list.addQuadEx(corners[0], corners[1], corners[2], corners[3], 0xFF00D0FF, 2);
    }
    if (!self.show_colliders) return;
    const rects = engine.tilemap.solidRects(self.runtime_ctx.allocator, map) catch return;
    defer self.runtime_ctx.allocator.free(rects);
    const colour: u32 = if (selected) 0xFF60FF60 else 0x9060FF60;
    for (rects) |rect| {
        const centre = engine.tilemap.cellToWorld(
            transform,
            component.cell_size,
            @as(f32, @floatFromInt(rect.x)) + @as(f32, @floatFromInt(rect.w - 1)) / 2,
            @as(f32, @floatFromInt(rect.y)) + @as(f32, @floatFromInt(rect.h - 1)) / 2,
        );
        const corners = self.quadCorners(.{
            .translation = .{ .x = centre.x, .y = centre.y, .z = 0 },
            .rotation = transform.rotation,
            .scale = .{ .x = @as(f32, @floatFromInt(rect.w)) * component.cell_size * transform.scale.x, .y = @as(f32, @floatFromInt(rect.h)) * component.cell_size * transform.scale.y },
        });
        draw_list.addQuadEx(corners[0], corners[1], corners[2], corners[3], colour, 1.5);
    }
}

/// The rectangle a tilemap covers, as the transform of a unit quad — what picking and the selection
/// outline test against.
fn tilemapBounds(map: *const engine.asset.tilemap, component: engine.Tilemap, transform: engine.scene.Transform) math.Transform2D {
    const centre = engine.tilemap.cellToWorld(
        transform,
        component.cell_size,
        @as(f32, @floatFromInt(map.width - 1)) / 2,
        @as(f32, @floatFromInt(map.height - 1)) / 2,
    );
    return .{
        .translation = .{ .x = centre.x, .y = centre.y, .z = transform.position.z },
        .rotation = transform.rotation,
        .scale = .{ .x = @as(f32, @floatFromInt(map.width)) * component.cell_size * transform.scale.x, .y = @as(f32, @floatFromInt(map.height)) * component.cell_size * transform.scale.y },
    };
}

/// A tilemap entity's quads, from the cache or rebuilt if its component or transform changed since.
/// A failure is cached too, with no quads, so it is reported once rather than every frame.
fn tiles(self: *Application, uuid: EntityUuid) !*TileCache {
    const allocator = self.runtime_ctx.allocator;
    const component = self.scene.get(uuid, tilemap_component.?).?.*;
    const transform = self.scene.get(uuid, transform_component).?.*;
    const entry = try self.tile_cache.getOrPut(allocator, uuid);
    if (entry.found_existing) {
        if (std.meta.eql(entry.value_ptr.component, component) and std.meta.eql(entry.value_ptr.transform, transform)) return entry.value_ptr;
        allocator.free(entry.value_ptr.quads);
    }
    entry.value_ptr.* = .{ .component = component, .transform = transform, .quads = &.{}, .failure = null };
    entry.value_ptr.quads = self.buildTiles(component, transform) catch |err| {
        entry.value_ptr.failure = err;
        return entry.value_ptr;
    };
    return entry.value_ptr;
}

fn buildTiles(self: *Application, component: engine.Tilemap, transform: engine.scene.Transform) ![]engine.Renderer2D.Quad {
    const assets = self.runtime_ctx.assets();
    // Whether the *editor* holds a reference, not whether the tilemap is loaded: loads are counted,
    // and one somebody else loaded is gone when they unload it.
    if (!self.holdsTilemap(component.map)) {
        try self.loaded_tilemaps.ensureUnusedCapacity(self.runtime_ctx.allocator, 1);
        try assets.loadTilemap(component.map);
        self.loaded_tilemaps.appendAssumeCapacity(component.map);
    }
    const map = assets.tilemap(component.map).?;
    return engine.tilemap.buildQuads(config, self.runtime_ctx.allocator, &self.atlases, map, component, transform, game.world_per_pixel);
}

fn holdsTilemap(self: *const Application, handle: engine.asset.TilemapHandle) bool {
    for (self.loaded_tilemaps.items) |held| if (held.eql(handle)) return true;
    return false;
}

/// The unit quad's corners under `transform`, on screen.
fn quadCorners(self: *Application, transform: math.Transform2D) [4]ig.Vec2 {
    const signs = [4][2]f32{ .{ -0.5, -0.5 }, .{ 0.5, -0.5 }, .{ 0.5, 0.5 }, .{ -0.5, 0.5 } };
    const cos = @cos(transform.rotation);
    const sin = @sin(transform.rotation);
    var corners: [4]ig.Vec2 = undefined;
    for (&corners, signs) |*corner, sign| {
        const x = sign[0] * transform.scale.x;
        const y = sign[1] * transform.scale.y;
        corner.* = self.toScreen(.{
            .x = transform.translation.x + x * cos - y * sin,
            .y = transform.translation.y + x * sin + y * cos,
        });
    }
    return corners;
}

/// World to ImGui's coordinates, which are screen coordinates: through the camera to pixels, then
/// back down by the framebuffer scale.
fn toScreen(self: *Application, world: math.Vec2f) ig.Vec2 {
    const pixel = self.camera.worldToScreen(world, self.framebufferSize());
    const scale = ig.getIO().?.display_framebuffer_scale;
    return .{ .x = pixel.x / scale.x, .y = pixel.y / scale.y };
}

/// Select the nearest sprite under the cursor, or clear the selection over empty space.
///
/// Nearest is smallest `z`: the renderer draws farthest first, so the smallest `z` is what is on top
/// where the click landed. Tested against the sprite's drawn rectangle, not its collider — every
/// entity is drawn, not every one collides.
fn pick(self: *Application, cursor: math.Vec2f) void {
    const scale = ig.getIO().?.display_framebuffer_scale;
    const pixel = math.Vec2f{ .x = cursor.x * scale.x, .y = cursor.y * scale.y };
    const world = self.camera.screenToWorld(pixel, self.framebufferSize());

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
            const t = tilemapBounds(map, item.tilemap.*, item.transform.*);
            const bounds: engine.physics.Collider = .{ .shape = .{ .box = .{ .half_extents = .{ .x = @abs(t.scale.x) * 0.5, .y = @abs(t.scale.y) * 0.5 } } } };
            if (!engine.physics.Placed.place(bounds, .{ .x = t.translation.x, .y = t.translation.y }, t.rotation).containsPoint(world)) continue;
            if (t.translation.z < best_z) {
                best_z = t.translation.z;
                best = item.uuid;
            }
        }
    }
    self.selected = best;
}

/// The entity's sprite as the game draws it. The entity must have a transform and a sprite.
fn resolve(self: *Application, uuid: EntityUuid) !engine.Renderer2D.Quad {
    const transform = self.scene.get(uuid, transform_component).?.*;
    const sprite = self.scene.get(uuid, sprite_component).?.*;
    return self.atlases.resolve(sprite.ref, sprite.placement(transform, game.world_per_pixel));
}

fn markDirty(self: *Application) void {
    self.dirty = true;
}

fn save(self: *Application) !void {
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
    self.dirty = false;
    self.setStatus("saved {d} entities", .{self.scene.count()});
}

fn revert(self: *Application) !void {
    const reloaded = readScene(self.runtime_ctx.allocator, self.runtime_ctx.io) catch |err| {
        self.setStatus("revert failed: {t}", .{err});
        return;
    };
    self.scene.deinit();
    self.scene = reloaded;
    if (self.selected) |uuid| if (!self.scene.contains(uuid)) {
        self.selected = null;
    };
    self.dirty = false;
    self.setStatus("reverted to {s}", .{options.scene_path});
}

/// The scene *source* file, not its built artifact: the editor edits what is committed, and the next
/// `zig build` turns it into the artifact the game loads.
fn readScene(allocator: std.mem.Allocator, io: std.Io) !Scene {
    const bytes = try std.Io.Dir.cwd().readFileAlloc(io, options.scene_path, allocator, .limited(16 << 20));
    defer allocator.free(bytes);
    var diagnostics: engine.scene.Diagnostics = .{};
    return Scene.parse(allocator, bytes, &diagnostics) catch |err| {
        log.err("{s}: {t} {f}", .{ options.scene_path, err, diagnostics });
        return err;
    };
}

fn setStatus(self: *Application, comptime format: []const u8, args: anytype) void {
    var buffer: [160]u8 = undefined;
    const text = std.fmt.bufPrint(&buffer, format, args) catch buffer[0..];
    self.status.set(text) catch {};
}

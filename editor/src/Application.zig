//! The editor: its parts, and the four callbacks the runtime drives (`onInit`, `onUpdate`, `onEvent`,
//! `onRender`). Each part owns its state and takes what it reads of the others on each call:
//!
//! - `Document` — the scene, the selection, the history and the tilemaps being painted, and what
//!   changes them as a whole: the clipboard, undo and redo, save, revert, a brush stroke;
//! - `SceneView` — the viewport window and the scene seen through it: drawing, overlays, grid, gizmo,
//!   camera, picking, the brush;
//! - `PlaySession` — the game playing the scene, paused or stepped;
//! - `Project` — the project: its game built, run and exported, new projects made;
//! - `panels/` — the Hierarchy, Inspector, Assets and Log panels;
//! - `ui/` — `Commands`, the palette, the menu, the toolbar, the status bar and the dialogs: the UI
//!   over every part, and so the only code that takes the application.
//!
//! What stays here is what they share — its canvas and the UI, the registry index, the scenes and
//! prefabs served from source, the editor's asset references, the status line, the game's library —
//! and the composition.
//!
//! **An app like any other** (`application`): it declares the one canvas it draws its UI to and asks
//! before it closes, and the runtime makes the window (`root.zig` says what it is). It plays its game
//! the way the runtime runs one — as an app it hosts (`PlaySession`).

const std = @import("std");
const engine = @import("egg-9");
const application = @import("application");
const imgui = @import("imgui_integration");
const options = @import("editor_options");
const GameLibrary = @import("play/GameLibrary.zig");
const RecentProjects = @import("project/RecentProjects.zig");
const Document = @import("document/Document.zig");
const SceneView = @import("scene_view/SceneView.zig");
const PlaySession = @import("play/play_session.zig").PlaySession;
const Status = @import("ui/Status.zig");
const RegistryIndex = @import("assets/RegistryIndex.zig");
const SourceAssets = @import("assets/SourceAssets.zig");
const AssetBrowser = @import("panels/AssetBrowser.zig");
const theme = @import("ui/theme.zig");
const icons = @import("ui/icons.zig");
const layout = @import("ui/layout.zig");
const menus = @import("ui/menus.zig");
const Commands = @import("ui/Commands.zig");
const Palette = @import("ui/Palette.zig");
const panels = @import("ui/panels.zig");
const Settings = @import("ui/Settings.zig");
const Naming = @import("ui/Naming.zig");
const ProjectDialog = @import("ui/ProjectDialog.zig");
const Project = @import("project/Project.zig");
const registering = @import("assets/registering.zig");
const Hierarchy = @import("panels/Hierarchy.zig");
const Inspector = @import("panels/Inspector.zig");
const Log = @import("panels/Log.zig");

const ig = imgui.ig;
const log = std.log.scoped(.editor);

const Application = @This();

/// One canvas, `.main`: its UI, the scene in a viewport inside it. Closing with unsaved edits asks
/// first (`confirm`).
pub const declaration: application.Declaration = .{
    .canvases = &.{.main},
    .gpu = true,
    .time_step = application.hertz(60),
    .on_close = .ask,
    // A build from the Project menu reinstalls the editor's assets too; what it draws is rebuilt when
    // the revision moves (`watchAssets`).
    .reload_assets = true,
};

ctx: application.Context(declaration),
gui: *imgui.Gui,
/// Where ImGui keeps the window layout between runs — the user's settings directory, versioned by
/// `panels.layout_version` — or `null` when there is no such directory, and the layout is not remembered.
ini_path: ?[:0]u8,
/// "Reset layout" was chosen: rebuild the default before the dockspace is next submitted.
reset_layout: bool = false,
/// Frames until each panel declared `front` is focused, bringing its tab in front of the others in its
/// slot: set when the default layout is built, acted on the frame after, once the windows are in their
/// dock nodes. Docking order does not decide which tab shows, and a tab's id is a hash only ImGui
/// computes (`editor/CLAUDE.md`, the layout).
bring_front: u2 = 0,
/// Which panels are open, remembered between runs.
settings: Settings,
/// An action that would lose unsaved edits, waiting on the user's answer.
confirm: ?Confirm = null,
/// The editor is done: the next `onUpdate` asks the runtime to end it.
quit: bool = false,
/// The last update's step, for ImGui's frame timing and the camera's controls.
dt: f32 = 1.0 / 60.0,
show_demo: bool = false,
status: Status = .{},
/// The game's atlases and tilemaps by name, from its registry: what the pickers and the Assets panel
/// offer, and where each tilemap's source is.
registry_index: RegistryIndex,
/// The registry's scenes and prefabs served from their source files over the runtime's assets, so one
/// made or written here needs no build. What the document — and through it the drawing and the game it
/// plays — loads through.
sources: SourceAssets,
/// When the registry's file was last seen to change, polled every second (`watchRegistry`): an asset
/// added with `asset-reg` while the editor runs is listed without a restart.
registry_changed: ?std.Io.Timestamp = null,
/// Updates since the registry was last looked at.
registry_watch: u32 = 0,
/// The assets' revision as last seen (`watchAssets`): a reload after a build moves it.
assets_revision: u64 = 0,
/// The game, loaded from the library its project builds: what Play plays, reloaded when it is built
/// again (`watchGame`). `null` until one is built, or while one cannot be loaded.
game: ?GameLibrary = null,
/// Why play is about to start again, for the status line once it has: set with a pending play.
play_again: ?[]const u8 = null,
/// Libraries a play ran on before its code was swapped for a rebuilt one's (`watchGame`), kept loaded
/// until it stops: the game's state may point into any of them — a vtable, a literal, a function.
retired: std.ArrayList(GameLibrary) = .empty,
/// Where the game's library is installed: absolute, owned.
game_path: []u8 = &.{},
/// Updates since the game's library was last looked at.
game_watch: u32 = 0,
/// The build of the library last loaded or refused, as its file's time: tried once each, so a library
/// refused — built by another engine — is not tried again until it is built again.
game_built: ?std.Io.Timestamp = null,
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
play: PlaySession(declaration) = .{},
hierarchy_panel: Hierarchy = .{},
inspector: Inspector = .{},
log_panel: Log = .{},
/// Every action the editor offers, its state this frame and what was asked of it.
commands: Commands = .{},
palette: Palette = .{},
naming: Naming = .{},
project_dialog: ProjectDialog = .{},
/// The project this editor is built for: building, running and exporting its game, and making new
/// projects, each `zig build` as a program of its own.
project: Project,
/// The projects opened last, shared by every project's editor.
recent_projects: RecentProjects,

/// What waits on the user's answer: closing, reverting, or opening the scene or the project at a path,
/// which it owns, with unsaved edits; or leaving for a new project's editor.
pub const Confirm = union(enum) {
    quit,
    revert,
    open: [:0]u8,
    open_project: [:0]u8,
    leave,
};

pub fn onInit(self: *Application, ctx: application.Context(declaration)) !void {
    const ini_path = layout.findLayoutFile(ctx);
    errdefer if (ini_path) |path| ctx.allocator.free(path);
    var settings = Settings.load(ctx.allocator, ctx.io, layout.findSettingsPath(ctx, "editor-settings.json"));
    errdefer settings.deinit(ctx.allocator);

    // The only thing drawing to the canvas, so it clears it; the scene is an image in a window.
    const gui = try imgui.Gui.create(ctx.allocator, .{
        .canvas = ctx.canvas(.main),
        .clipboard = ctx.clipboard(),
        .gpu = ctx.gpu(),
        .ini_path = ini_path,
        .clear_color = .{ .float = theme.background },
        .style = &theme.apply,
        .font = .{
            .ttf = @embedFile("inter_ttf"),
            .size = theme.font_size,
            .merged = .{ .ttf = @embedFile("lucide_ttf"), .first = icons.first, .last = icons.last, .drop = theme.icon_drop },
        },
        // The editor's own images — the viewport's, drawn 1:1, and sprite thumbnails — kept hard-edged:
        // a thumbnail shrinks or grows art of any kind, and blurring pixel art there hides what it is.
        .image_filter = .nearest,
    });
    errdefer gui.destroy();
    // Dragging inside the viewport is the scene's — a pan, a box select — not a move of its window.
    ig.getIO().?.config_windows_move_from_title_bar_only = true;
    const format = gui.canvasFormat();

    var project: Project = .init(ctx.allocator, ctx.io);
    errdefer project.deinit(ctx.allocator);
    var registry_index = RegistryIndex.read(ctx.allocator, ctx.io, project.paths.registry_path);
    errdefer registry_index.deinit();

    self.* = .{
        .ctx = ctx,
        .gui = gui,
        .ini_path = ini_path,
        .registry_index = registry_index,
        .settings = settings,
        .sources = undefined,
        .owned = undefined,
        .document = undefined,
        .view = undefined,
        .project = project,
        .recent_projects = .load(ctx.allocator, ctx.io, layout.findSharedSettingsPath(ctx, "projects.json")),
    };
    errdefer self.recent_projects.deinit(ctx.allocator);
    // This project, first among the recent ones — when it is one an editor can be opened on.
    if (RecentProjects.isProject(ctx.io, self.project.paths.build_root)) self.recent_projects.remember(ctx.allocator, ctx.io, self.project.paths.build_root);
    // The parts point into `self` — the registry index, the status line, the tile edits — which is where it
    // lives (`application`'s in-place init).
    self.sources = .init(ctx.allocator, ctx.io, ctx.assets, &self.registry_index);
    errdefer self.sources.deinit();
    self.registry_changed = self.findRegistryChange();
    try self.document.init(ctx.allocator, ctx.io, ctx.clipboard(), self.sources.assets(), &self.registry_index, &self.status, self.findFirstScene());
    errdefer self.document.deinit();
    try self.view.init(ctx.allocator, ctx.gpu(), format, &self.document.tile_edits, &self.status);
    errdefer self.view.deinit();
    // Through the tile edits, as the game it plays will be: the maps being painted are served as
    // painted.
    self.owned = .init(ctx.allocator, self.document.tile_edits.assets());
    self.game_path = try std.fs.path.join(ctx.allocator, &.{ self.project.paths.install_prefix, self.project.paths.game_library });
    GameLibrary.deleteStaleCopies(ctx.allocator, ctx.io, self.game_path);
    self.loadGame();
    self.status.set("opened {s}", .{self.document.scene_path});
    self.settings.rememberScene(ctx.allocator, self.document.scene_path) catch {};
    self.settings.save(ctx.allocator, ctx.io);
}

/// The scene to start on: the last one opened, while its file is there, or the one the editor was
/// built for (`project.zon`'s first scene).
fn findFirstScene(self: *Application) []const u8 {
    for (self.settings.recent_scenes.items) |scene| {
        std.Io.Dir.cwd().access(self.ctx.io, scene, .{}) catch continue;
        return scene;
    }
    return self.project.paths.first_scene;
}

/// A new, empty scene named `name`: written beside the registry's others (`scenes/<name>.json`),
/// registered under that name, and opened — asking first over unsaved edits. A file already there is
/// refused, never overwritten.
pub fn createScene(self: *Application, name: []const u8) !void {
    var stem_buffer: [64]u8 = undefined;
    const stem = registering.fileStem(&stem_buffer, name);
    if (stem.len == 0) return self.status.set("a scene needs a name", .{});
    var path_buffer: [96]u8 = undefined;
    const source = try std.fmt.bufPrint(&path_buffer, "scenes/{s}.json", .{stem});
    var empty: engine.scene.Scene = .init(self.ctx.allocator);
    defer empty.deinit();
    registering.writeNewScene(self.ctx.allocator, self.ctx.io, self.project.paths.registry_path, source, &empty) catch |err| switch (err) {
        error.PathAlreadyExists => return self.status.set("{s} is already there; open it instead", .{source}),
        else => return self.status.set("cannot write {s}: {t}", .{ source, err }),
    };
    _ = registering.register(self.ctx.allocator, self.ctx.io, &self.status, self.project.paths.registry_path, stem, source, .{ .scene = .{} }) orelse return;
    self.reloadRegistry();
    const path = try std.fs.path.join(self.ctx.allocator, &.{ registering.directory(self.project.paths.registry_path), source });
    defer self.ctx.allocator.free(path);
    try self.openScene(path, false);
}

/// The selected entity's components as a prefab named `name` (`prefabs/<name>.json`), registered,
/// and the entity made its first instance: those components dropped from it and the prefab named in
/// their place, so it looks the same and now follows the prefab. One undo step for the scene. Its tag,
/// parent and transform stay its own — what an instance's always are — and its children stay
/// children: a prefab of several entities is not built.
pub fn saveAsPrefab(self: *Application, name: []const u8) !void {
    const document = &self.document;
    const uuid = document.selection.primary orelse return;
    const entity = document.scene.entity(uuid) orelse return;
    var prefab: engine.scene.Scene.Entity = entity;
    prefab.tag = null;
    prefab.parent = null;
    prefab.transform = null;
    if (engine.entities.eql(engine.scene.Scene.Entity, prefab, .{})) return self.status.set("nothing to make a prefab of: it has only a tag, a place and a parent", .{});
    var stem_buffer: [64]u8 = undefined;
    const stem = registering.fileStem(&stem_buffer, name);
    if (stem.len == 0) return self.status.set("a prefab needs a name", .{});
    var path_buffer: [96]u8 = undefined;
    const source = try std.fmt.bufPrint(&path_buffer, "prefabs/{s}.json", .{stem});
    var file: engine.scene.Scene = .init(self.ctx.allocator);
    defer file.deinit();
    _ = try file.create(document.prng.random(), prefab);
    registering.writeNewScene(self.ctx.allocator, self.ctx.io, self.project.paths.registry_path, source, &file) catch |err| switch (err) {
        error.PathAlreadyExists => return self.status.set("{s} is already there; pick another name", .{source}),
        else => return self.status.set("cannot write {s}: {t}", .{ source, err }),
    };
    const handle = registering.register(self.ctx.allocator, self.ctx.io, &self.status, self.project.paths.registry_path, stem, source, .{ .prefab = .{} }) orelse return;
    self.reloadRegistry();
    // The instance: its own tag, parent and place, and everything else the prefab's.
    try document.scene.replace(uuid, .{ .tag = entity.tag, .parent = entity.parent, .transform = entity.transform, .prefab = handle.prefab });
    document.prefabs.forget(handle.prefab);
    self.status.set("saved {s} as the prefab {s}", .{ if (entity.tag) |t| t.text() else "the entity", stem });
}

/// Read the registry again, in place — everything that holds the index holds a pointer to this field —
/// so what was added, renamed or removed is listed now. The scenes and prefabs served from source are
/// found through it at their next load.
pub fn reloadRegistry(self: *Application) void {
    const fresh = RegistryIndex.read(self.ctx.allocator, self.ctx.io, self.project.paths.registry_path);
    self.registry_index.deinit();
    self.registry_index = fresh;
    self.registry_changed = self.findRegistryChange();
}

/// Once a second: the registry reread when its file changed — written by `asset-reg`, by hand, or by
/// a checkout.
fn watchRegistry(self: *Application) void {
    self.registry_watch += 1;
    if (self.registry_watch < 60) return;
    self.registry_watch = 0;
    const changed = self.findRegistryChange() orelse return;
    if (self.registry_changed) |seen| if (seen.nanoseconds == changed.nanoseconds) return;
    self.reloadRegistry();
    self.status.set("the registry changed; reread", .{});
}

/// What was built from assets built again when the runtime reloaded them after a build (the editor
/// declares `reload_assets`): the drawing's quads and bodies, the parsed prefabs — and the game, if it
/// plays, started again, since a game builds its quads once, when it starts.
fn watchAssets(self: *Application) void {
    const revision = self.ctx.assets.revision();
    if (revision == self.assets_revision) return;
    self.assets_revision = revision;
    self.view.drawing.forgetBuilt();
    self.document.prefabs.forgetAll();
    if (self.play.playing()) {
        self.stopPlay("the assets changed; playing again", .{});
        self.play.pending = .play;
    } else self.status.set("the assets changed; drawn again", .{});
}

/// Load the game's library, if it is built; why not, in the status line, if it is and cannot be.
fn loadGame(self: *Application) void {
    self.game = self.loadBuilt();
}

/// The game's library as built now, loaded; `null`, with why in the status line, when it cannot be.
fn loadBuilt(self: *Application) ?GameLibrary {
    self.game_built = GameLibrary.findBuild(self.ctx.io, self.game_path);
    const loaded = GameLibrary.load(self.ctx.allocator, self.ctx.io, self.game_path) catch |err| {
        if (err == error.LibraryNotBuilt) {
            log.info("{s} is not built yet: Build (Ctrl+B) makes it", .{self.game_path});
        } else self.status.set("cannot load the game ({t}): {s}", .{ err, self.game_path });
        return null;
    };
    log.info("loaded the game from {s}", .{self.game_path});
    return loaded;
}

/// Once a second: the game's library loaded again when it was built again — by Build, or a build in a
/// terminal — so the game's new code plays with the editor still open. The rebuilt library is loaded
/// before the running one goes, so one that cannot be loaded leaves the game as it was. While the game
/// plays, its code is swapped under its state when the state's layout and the declaration are the same
/// (`PlaySession.swap`), the old library kept until play stops; otherwise play starts again on the new
/// code, saying why. The edits, the history and the selection are never touched.
fn watchGame(self: *Application) void {
    self.game_watch += 1;
    if (self.game_watch < 60) return;
    self.game_watch = 0;
    const built = GameLibrary.findBuild(self.ctx.io, self.game_path) orelse return;
    if (self.game_built) |tried| if (tried.nanoseconds == built.nanoseconds) return;
    const fresh = self.loadBuilt() orelse return;
    var old = self.game;
    self.game = fresh;
    if (!self.play.playing()) {
        if (old) |*library| library.unload(self.ctx.allocator, self.ctx.io);
        self.status.set("the game was rebuilt; reloaded", .{});
        return;
    }
    if (self.play.swap(fresh.api)) |_| {
        if (old) |library| self.retired.append(self.ctx.allocator, library) catch {
            // Nowhere to keep it: the game's state may point into it, so play stops before it goes.
            self.stopPlay("the game was rebuilt; playing again", .{});
            var unkept = library;
            unkept.unload(self.ctx.allocator, self.ctx.io);
            self.play.pending = .play;
            return;
        };
        self.status.set("the game was rebuilt; its new code plays on", .{});
        return;
    } else |err| {
        switch (err) {
            error.LayoutChanged => {
                self.stopPlay("the game was rebuilt and its state's layout changed", .{});
                self.play_again = "the rebuilt game's state is laid out differently";
            },
            error.DeclarationChanged => {
                self.stopPlay("the game was rebuilt and declares other canvases, step or device", .{});
                self.play_again = "the rebuilt game declares other canvases, step or device";
            },
            else => {
                const why = self.failureOf(err);
                log.err("the rebuilt game's reload failed: {s}", .{why});
                self.stopPlay("stopped: the rebuilt game's reload failed ({s})", .{why});
            },
        }
        if (old) |*library| library.unload(self.ctx.allocator, self.ctx.io);
        if (err != error.GameFailed) self.play.pending = .play;
    }
}

/// Close every library a stopped play ran on before the one it ended on. After the game has stopped:
/// its state may have pointed into them.
fn releaseRetired(self: *Application) void {
    for (self.retired.items) |*library| library.unload(self.ctx.allocator, self.ctx.io);
    self.retired.clearRetainingCapacity();
}

fn findRegistryChange(self: *Application) ?std.Io.Timestamp {
    const stat = std.Io.Dir.cwd().statFile(self.ctx.io, self.project.paths.registry_path, .{}) catch return null;
    return stat.mtime;
}

/// Edit the scene at `path` — asking first while there are unsaved edits, unless that was `asked` —
/// framed afresh and remembered. Not while the game plays, which may be playing this scene.
pub fn openScene(self: *Application, path: []const u8, asked: bool) !void {
    if (self.play.playing()) {
        self.status.set("stop the game to open another scene", .{});
        return;
    }
    if (self.document.history.dirty() and !asked) {
        self.clearConfirm();
        self.confirm = .{ .open = try self.ctx.allocator.dupeSentinel(u8, path, 0) };
        return;
    }
    try self.document.open(path);
    // Opened only if the document now edits it: one that cannot be read leaves the old.
    if (!std.mem.eql(u8, self.document.scene_path, path)) return;
    self.view.framed = false;
    try self.settings.rememberScene(self.ctx.allocator, self.document.scene_path);
    self.settings.save(self.ctx.allocator, self.ctx.io);
}

/// Edit the project in `directory` instead: its editor built and started, and this one closed —
/// asking first while there are unsaved edits, unless that was `asked`. Not while the game plays.
pub fn openProject(self: *Application, directory: []const u8, asked: bool) !void {
    if (self.play.playing()) return self.status.set("stop the game to open another project", .{});
    if (!RecentProjects.isProject(self.ctx.io, directory)) return self.status.set("{s} is not a project: it needs a build.zig and a project.zon", .{directory});
    if (self.document.history.dirty() and !asked) {
        self.clearConfirm();
        self.confirm = .{ .open_project = try self.ctx.allocator.dupeSentinel(u8, directory, 0) };
        return;
    }
    self.recent_projects.remember(self.ctx.allocator, self.ctx.io, directory);
    try self.project.openProject(self.ctx.allocator, self.ctx.io, &self.status, directory);
}

/// Drop what was waiting on an answer, and what it owned.
pub fn clearConfirm(self: *Application) void {
    const pending = self.confirm orelse return;
    switch (pending) {
        .open, .open_project => |path| self.ctx.allocator.free(path),
        .quit, .revert, .leave => {},
    }
    self.confirm = null;
}

pub fn onDeinit(self: *Application) void {
    // A build and the game run as programs of their own: interrupted, and waited for.
    self.project.deinit(self.ctx.allocator);
    // The game first: it renders into the viewport's target. And before its library goes: no pointer
    // into the library may outlive play.
    self.play.stop(self.ctx.allocator);
    self.releaseRetired();
    self.retired.deinit(self.ctx.allocator);
    if (self.game) |*game| game.unload(self.ctx.allocator, self.ctx.io);
    self.ctx.allocator.free(self.game_path);
    self.recent_projects.deinit(self.ctx.allocator);
    self.view.deinit();
    self.hierarchy_panel.deinit(self.ctx.allocator);
    self.asset_browser.deinit();
    // The references before the edits they are served through.
    self.owned.deinit();
    self.document.deinit();
    self.sources.deinit();
    self.registry_index.deinit();
    self.clearConfirm();
    self.settings.deinit(self.ctx.allocator);
    // ImGui writes the layout file as it goes, so the path outlives the context.
    self.gui.destroy();
    if (self.ini_path) |path| self.ctx.allocator.free(path);
}

/// The editor reads its input through ImGui (`onEvent`), so the input it is handed goes unread.
pub fn onUpdate(self: *Application, _: engine.Input, time_step: std.Io.Duration) !application.Request {
    if (self.quit) return .quit;
    self.dt = engine.utils.time.seconds(time_step);
    self.watchRegistry();
    self.watchAssets();
    self.watchGame();
    if (try self.project.poll(self.ctx.allocator, self.ctx.io, &self.status)) |event| switch (event) {
        // A new project's editor beside this one: offer to close this one.
        .project_made => if (self.confirm == null) {
            self.confirm = .leave;
        },
        // The project opened in this one's place, unsaved edits already asked about.
        .project_opened => self.quit = true,
    };
    // Here, between frames, because recreating the target waits for the device: see `applyResize`.
    self.view.viewport.applyResize() catch |err| log.err("viewport: {t}", .{err});
    self.play.applyResizes();
    if (self.play.pending) |transition| {
        self.play.pending = null;
        switch (transition) {
            .play => self.startPlay(),
            .stop => self.stopPlay("stopped", .{}),
            .restart => {
                self.stopPlay("playing again", .{});
                self.startPlay();
            },
        }
    }

    if (self.play.playing()) {
        const request = self.play.tick(time_step) catch |err| {
            const why = self.failureOf(err);
            log.err("game update failed: {s}", .{why});
            self.stopPlay("stopped: the game's update failed ({s})", .{why});
            return .none;
        };
        if (request == .quit) self.stopPlay("stopped by the game", .{});
    }
    return .none;
}

pub fn onEvent(self: *Application, event: engine.WindowSystem.Event) !void {
    self.gui.handleEvent(event);
    // Not `Gui.captures`: with the scene in a window of the UI, ImGui wants the keyboard whenever that
    // window is focused, and would keep every key from the game. The game has the keyboard while one of
    // its viewports is focused and the pointer while one is hovered — last frame's, since events arrive
    // before this frame's UI is built (`PlaySession.route`).
    self.play.route(event);
    switch (event) {
        // Not at once with unsaved edits: closing is only a request (`on_close = .ask`), and the editor
        // answers it once the user has (`menus.confirmDialog`).
        .window_quit => if (self.document.history.dirty()) {
            self.confirm = .quit;
        } else {
            self.quit = true;
        },
        else => {},
    }
}

pub fn onRender(self: *Application, frame: engine.rendering.Frame) !void {
    try self.gui.newFrame(self.dt);
    imgui.gizmo.beginFrame();
    // Every edit this frame — and on until no widget is held — is one session of the history.
    try self.document.history.begin(&self.document.scene);
    // What each command can do this frame, found once, then the keys pressed: asked, and run with
    // whatever the menus and panels ask once they are drawn.
    self.commands.refresh(self);
    self.commands.readKeys(self);
    try menus.menuBar(self);
    // The bars before the dockspace, which fills what they leave of the window.
    menus.toolbar(self);
    menus.statusBar(self);
    const main_viewport = ig.getMainViewport().?;
    const dockspace = layout.dockspaceId();
    if (self.reset_layout) {
        layout.build(dockspace, main_viewport.work_size);
        self.reset_layout = false;
        self.bring_front = 2;
    } else if (layout.ensure(dockspace, main_viewport.work_size)) self.bring_front = 2;
    _ = ig.dockSpaceOverViewportEx(dockspace, main_viewport, .{}, null);

    // Starting play hands the game the keyboard: it reads keys while the viewport window is focused
    // (`InputState.forwards`), and choosing Play from the menu leaves the focus on whatever had it.
    if (self.play.pending) |transition| if (transition == .play) ig.setWindowFocusStr(panels.title(.viewport));
    // The scene as drawn, rebuilt here before any panel reads it rather than by the viewport, which
    // draws nothing while the game plays or its tab is hidden. After the menus, whose shortcuts edit;
    // an edit a panel makes below shows the next frame.
    try self.document.refreshView();
    self.document.seedTilemaps();
    // The frame after the default layout is built, the panels declared `front` are focused.
    const bringing_front = self.bring_front == 1;
    if (self.bring_front > 0) self.bring_front -= 1;
    for (std.enums.values(panels.Id)) |id| {
        const open = self.settings.open.getPtr(id);
        if (!open.*) continue;
        if (bringing_front and panels.panel(id).front) ig.setNextWindowFocus();
        try self.showPanel(id, open);
        // Closed by its own button: remembered.
        if (!open.*) self.settings.save(self.ctx.allocator, self.ctx.io);
    }
    try menus.confirmDialog(self);
    try self.palette.show(self);
    try self.naming.show(self);
    try self.project_dialog.show(self);
    if (self.show_demo) ig.showDemoWindow(&self.show_demo);
    self.play.showPanels(self.gui);
    try self.commands.runAsked(self);

    // A gesture ends when nothing is held — no widget, no handle: a drag is one step back, not one per
    // frame. ImGuizmo is not an ImGui item, so its drag is asked about separately.
    if (!ig.isAnyItemActive() and !imgui.gizmo.isUsing()) try self.document.history.commit(&self.document.scene);

    if (self.play.playing()) {
        // The game draws itself, through its own camera, into its canvases — the viewport and any panels.
        // The authored scene and its overlays wait until play stops.
        self.play.render(frame) catch |err| {
            const why = self.failureOf(err);
            log.err("game render failed: {s}", .{why});
            self.status.set("stopping: the game's render failed ({s})", .{why});
            self.play.pending = .stop;
        };
    } else try self.view.render(frame);
    try self.gui.render(frame);
}

/// Draw the panel `id`: the one place each panel is called, with what it takes. A new panel is its file,
/// its entry in `panels` and an arm here.
fn showPanel(self: *Application, id: panels.Id, open: *bool) !void {
    switch (id) {
        .hierarchy => try self.hierarchy_panel.show(&self.document, &self.commands, &self.registry_index, open),
        .inspector => self.inspector.show(self.gui, &self.document, &self.view, &self.registry_index, &self.owned, open),
        .assets => if (self.asset_browser.show(self.ctx.allocator, self.ctx.io, self.project.paths.registry_path, &self.registry_index, &self.owned, self.gui, open)) |request| switch (request) {
            .open_scene => |scene| {
                const path = try self.registry_index.sourcePath(self.ctx.allocator, scene.source_path);
                defer self.ctx.allocator.free(path);
                try self.openScene(path, false);
            },
            .register => |file| {
                _ = registering.register(self.ctx.allocator, self.ctx.io, &self.status, self.project.paths.registry_path, file.name, file.source_path, file.metadata) orelse return;
                self.reloadRegistry();
                self.asset_browser.rescan();
            },
        },
        .log => self.log_panel.show(self.ctx.io, open),
        .viewport => try self.view.window(self.gui, &self.document, &self.owned, &self.registry_index, self.dt, self.play.playing()),
    }
}

/// Start the game with the scene as it is now served as its asset, unsaved edits included
/// (`PlaySession.start`), and the maps being painted served as painted.
fn startPlay(self: *Application) void {
    var diagnostics: engine.entities.Diagnostics = .{};
    const game = if (self.game) |*game| game else return self.status.set("no game to play: Build (Ctrl+B) makes it", .{});
    self.play.start(self.ctx, game.api, self.document.tile_edits.assets(), &self.view.viewport, self.gui.canvasFormat(), &self.document.scene, self.editedScene(), &diagnostics) catch |err| {
        self.status.set("cannot play: {s} {f}", .{ self.failureOf(err), diagnostics });
        return;
    };
    if (self.play_again) |why| {
        self.status.set("playing again from the start: {s}", .{why});
        self.play_again = null;
    } else self.status.set("playing", .{});
}

/// The scene being edited as the registry names it, so the game playing it loads the edits — or
/// `null`, with a warning, when the registry has no entry for its file: the game then plays what was
/// built.
fn editedScene(self: *Application) ?engine.asset.SceneHandle {
    const path = self.document.scene_path;
    const entry = self.registry_index.findBySource(RegistryIndex.Scene, self.ctx.allocator, self.registry_index.scenes, path) catch |err| {
        log.warn("finding {s} in the registry: {t}", .{ path, err });
        return null;
    } orelse {
        log.warn("{s} is not in the registry; the game plays its scenes as built", .{path});
        return null;
    };
    return entry.handle;
}

/// Why play failed: the game's own error by name, when the game failed, or the editor's.
fn failureOf(self: *Application, err: anyerror) []const u8 {
    if (err == error.GameFailed) if (self.play.failure) |*failure| return failure.text();
    return @errorName(err);
}

fn stopPlay(self: *Application, comptime format: []const u8, args: anytype) void {
    if (!self.play.playing()) return;
    self.play.stop(self.ctx.allocator);
    self.releaseRetired();
    self.status.set(format, args);
}

/// Play or stop, at the next `onUpdate` (`PlaySession.pending`).
pub fn togglePlay(self: *Application) void {
    self.play.pending = if (self.play.playing()) .stop else .play;
}

/// Stop and play again at the next `onUpdate`: the game's state from its start, on its current code —
/// for when a code reload kept a state the new code no longer means the same way.
pub fn restartPlay(self: *Application) void {
    if (self.play.playing()) self.play.pending = .restart;
}

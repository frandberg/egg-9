//! The editor: its parts, and the four callbacks the runtime drives (`onInit`, `onUpdate`, `onEvent`,
//! `onRender`). Each part owns its state and takes what it reads of the others on each call:
//!
//! - `Document` — the scene, the selection, the history and the tilemaps being painted, and what
//!   changes them as a whole: the clipboard, undo and redo, save, revert, a brush stroke;
//! - `SceneView2D` — the viewport window and the scene seen through it: drawing, overlays, grid, gizmo,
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
const GameLibraries = @import("play/GameLibraries.zig");
const RecentProjects = @import("settings/RecentProjects.zig");
const asset_module = @import("asset");
const ViewOptions = @import("ui/ViewOptions.zig");
const document_file = @import("document/document.zig");
const Parts2D = @import("document/Parts2D.zig");
const Document2D = document_file.Document(.scene2d);
const Document3D = document_file.Document(.scene3d);
const clipboard = @import("document/clipboard.zig");
const unregistered = @import("assets/unregistered.zig");
const SceneView2D = @import("scene_view2d/SceneView2D.zig");
const SceneView3D = @import("scene_view3d/SceneView3D.zig");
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
const Settings = @import("settings/Settings.zig");
const settings_file = @import("settings/file.zig");
const Naming = @import("ui/Naming.zig");
const ProjectDialog = @import("ui/ProjectDialog.zig");
const file_dialog = @import("file_dialog");
const welcome = @import("ui/welcome.zig");
const Project = @import("project/Project.zig");
const registering = @import("assets/registering.zig");
const Hierarchy = @import("panels/Hierarchy.zig");
const Inspector = @import("panels/Inspector.zig");
const Log = @import("panels/Log.zig");
const RigPanel = @import("panels/RigPanel.zig");
const RigDocument = @import("rig_document/RigDocument.zig");
const RigView = @import("rig_view/RigView.zig");
const starter = @import("rig_document/starter.zig");

const ig = imgui.ig;
const log = std.log.scoped(.editor);

const Application = @This();

/// One canvas, `.main`: its UI, the scene in a viewport inside it. Closing with unsaved edits asks
/// first (`confirm`).
pub const declaration: application.Declaration = .{
    .canvases = &.{.main},
    .gpu = true,
    // What the game it plays is lent a bus of, and the Assets panel previews a sound through.
    .audio = true,
    .time_step = application.hertz(60),
    .on_close = .ask,
    // A build from the editor reinstalls the game's assets, which the editor serves; what it
    // draws is rebuilt when the revision moves (`watchAssets`).
    .reload_assets = true,
    // A project is opened from the command line or the settings, never a scene its host names.
    .start_scene = false,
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
/// Seconds since the last frame drawn, for ImGui's frame timing and the camera's controls: frames come
/// at the display's pace, not the step's. Held between a millisecond and a tenth of a second, so a
/// stall does not throw a flown camera across the scene.
dt: f32 = 1.0 / 60.0,
/// When the last frame was drawn, on the `awake` clock.
last_frame: ?std.Io.Timestamp = null,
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
/// The steps' time since the registry and the game's library were last looked at (`onUpdate`).
since_watched: std.Io.Duration = .zero,
/// The assets' revision as last seen (`watchAssets`): a reload after a build moves it.
assets_revision: u64 = 0,
/// The game, loaded from the library its project builds: what Play plays, reloaded when it is built
/// again (`watchGame`). Only while a project is open.
games: GameLibraries = undefined,
/// Why play is about to start again, for the status line once it has: set with a pending play.
play_again: ?[]const u8 = null,
/// The editor's own references to what it draws — atlases, tilemaps, meshes — never whether something
/// is loaded: a map a hosted game loaded is gone when the game unloads it (`engine.AssetSet`). Loaded
/// through what the document serves (`servedBy`): a 2D scene's tile edits, so a map being painted is
/// drawn as painted.
owned: engine.AssetSet,
asset_browser: AssetBrowser = .{},
/// The scene being edited, of the kind its file says: what the project's parts are about — the view,
/// `owned`, play.
document: Opened,
/// A prefab edited over a 2D scene, while one is (`openPrefab`): what the panels, the commands and the
/// frame's history are about until Back (`editing`). The scene stays as it was behind it, its unsaved
/// edits and its undo included.
prefab_document: ?Document2D = null,
/// The scene's camera while a prefab is edited over it, put back on leaving.
scene_camera: ?engine.camera.Camera = null,
/// A prefab to open over the scene, or leaving the one open: asked for this frame and done at the top of
/// the next (`applyPrefabChange`), so a frame's history is begun and committed on one document.
prefab_change: ?PrefabChange = null,
/// A scene to open, owned: asked for this frame and opened at the top of the next (`applySceneChange`),
/// for the same reason — and because one of the other kind frees the document the frame is drawing.
scene_change: ?[:0]u8 = null,
/// The editor's one viewport — the scene in a dockable window — which the view of either kind draws
/// into and a game playing is shown in.
viewport: imgui.Viewport,
/// The toolbar's choices, the same whichever kind of scene is open.
view_options: ViewOptions = .{},
/// The view of a 2D scene, drawing into the viewport.
view2d: SceneView2D,
/// The view of a 3D scene, drawing into the same viewport.
view3d: SceneView3D,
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
/// A native folder pick asked for, run at the top of the next `onUpdate` (`editor/CLAUDE.md`).
folder_pick: ?FolderPurpose = null,
/// The project open, if one is, and building, running and exporting its game, and making and opening
/// projects, each `zig build` as a program of its own. While none is open, the editor shows only its
/// welcome (`ui/welcome.zig`), and every part of a project's — `registry_index` aside, which is empty —
/// is undefined.
project: Project = .{},
/// The projects opened last, shared by every run of the editor.
recent_projects: RecentProjects,
/// A project built to be opened while the one open had unsaved edits, waiting on the user's answer
/// (`Confirm.switch_project`).
built_to_open: ?Project.Opened = null,
/// The rig open in the Rig tab, if one is (`editor/CLAUDE.md`, the rig document): on the heap, its own
/// selection and history, beside the scene.
rig: ?*RigDocument = null,
/// The rig seen: its renderer, viewport and previews.
rig_view: RigView,
rig_panel: RigPanel = .{},
/// Whether the Rig tab was the last window focused: Save, Undo, Delete and the like act on the rig
/// while it is (`Commands`).
rig_front: bool = false,
/// A rig to open, or the one open to close: asked for this frame and done at the top of the next
/// (`applyRigChange`), so a frame's rig session begins and commits on one document.
rig_change: ?RigChange = null,

pub const RigChange = union(enum) {
    open: asset_module.RigHandle,
    close,
};

/// What waits on the user's answer: closing, reverting, or opening the scene or the project at a path,
/// which it owns, with unsaved edits; switching to a project built to be opened (`built_to_open`); or
/// opening another prefab over, or leaving, a prefab with unsaved edits.
pub const Confirm = union(enum) {
    quit,
    revert,
    open: [:0]u8,
    open_project: [:0]u8,
    switch_project,
    open_prefab: engine.asset.PrefabHandle,
    leave_prefab,
    /// The rig's own, asked only when its changes cannot be saved — the engine would refuse them.
    revert_rig,
    close_rig,
    open_rig: asset_module.RigHandle,
};
/// What `onInit` fails with: the edit view's renderer and the UI made on the canvas.
pub const InitError = engine.renderer2d.Renderer2D.InitError || imgui.Gui.CreateError;
/// What `onRender` fails with: the scene's view rebuilt, the UI and the edit view drawn, the panels'
/// work — the Assets panel's scan, a copy, a prefab saved — and out of memory.
pub const RenderError = OpenSceneError || engine.renderer2d.Renderer2D.RenderError || engine.renderer3d.Renderer3D.RenderError || imgui.Renderer.RenderError || engine.WindowSystem.Canvas.Error || unregistered.FindError || clipboard.WriteError || error{PrefabEmpty};

pub const PrefabChange = union(enum) {
    open: engine.asset.PrefabHandle,
    leave,
};

pub fn onInit(self: *Application, ctx: application.Context(declaration)) InitError!void {
    const ini_path = try layout.findLayoutFile(ctx);
    errdefer if (ini_path) |path| ctx.allocator.free(path);
    var settings = try Settings.load(ctx.allocator, ctx.io, try settings_file.findPath(ctx, "editor-settings.json"));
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

    self.* = .{
        .ctx = ctx,
        .gui = gui,
        .ini_path = ini_path,
        .registry_index = .empty(ctx.allocator),
        .settings = settings,
        .sources = undefined,
        .owned = undefined,
        .document = undefined,
        .viewport = .init(ctx.gpu(), format),
        .view2d = undefined,
        .view3d = undefined,
        .rig_view = undefined,
        .recent_projects = try .load(ctx.allocator, ctx.io, try settings_file.findPath(ctx, "projects.json")),
    };
    errdefer self.recent_projects.deinit(ctx.allocator);
    errdefer self.viewport.deinit();
    // The view is the editor's, whatever is open.
    try self.view2d.init(ctx.allocator, ctx.gpu(), &self.viewport, &self.view_options);
    errdefer self.view2d.deinit();
    try self.view3d.init(ctx.allocator, ctx.gpu(), &self.viewport, &self.view_options);
    errdefer self.view3d.deinit();
    try self.rig_view.init(ctx.allocator, ctx.gpu(), format);
    errdefer self.rig_view.deinit();
    try self.project.findCli(ctx.allocator, ctx.io, ctx.environ);
    if (self.findProjectToOpen()) |directory| self.beginOpen(directory);
}

/// The project to start on: the directory named on the command line, else the one opened last while
/// it is still a project. `null` opens on the welcome.
fn findProjectToOpen(self: *Application) ?[]const u8 {
    if (self.ctx.args.len > 0) return self.ctx.args[0];
    for (self.recent_projects.projects.paths.items) |directory| {
        if (Project.isProject(self.ctx.io, directory)) return directory;
    }
    return null;
}

/// Whether a project is open: everything of a project's is defined only while one is.
pub fn isOpen(self: *const Application) bool {
    return self.project.open != null;
}

/// Open the project in `directory` in the editor's place — built first, the open one staying as it is
/// meanwhile, when it has never been built (`Project.buildToOpen`).
fn beginOpen(self: *Application, directory: []const u8) void {
    var opened = Project.read(self.ctx.allocator, self.ctx.io, directory) catch |err| switch (err) {
        error.ProjectUnrecognized => return self.refuseNotAProject(directory),
        else => return self.status.set("cannot read the project in {s}: {t}", .{ directory, err }),
    };
    if (self.project.open) |open| if (std.mem.eql(u8, open.paths.build_root, opened.paths.build_root)) {
        opened.deinit();
        return self.status.set("{s} is already open", .{open.paths.name});
    };
    if (Project.isInstalled(self.ctx.allocator, self.ctx.io, opened.paths)) {
        self.switchTo(opened);
    } else self.project.buildToOpen(self.ctx.allocator, self.ctx.io, &self.status, opened);
}

fn refuseNotAProject(self: *Application, directory: []const u8) void {
    self.status.set("{s} is not a project: it needs " ++ Project.requirement, .{directory});
}

/// Close the project open, if one is, and open `opened` (owned from here) in its place.
fn switchTo(self: *Application, opened: Project.Opened) void {
    self.closeProject();
    const name = opened.paths.name;
    self.openProjectNow(opened) catch |err| {
        log.err("opening {s}: {t}", .{ name, err });
        self.status.set("cannot open {s}: {t}; the Log has why", .{ name, err });
    };
}

/// Open `opened` (owned from here): its assets served, its registry read, its last or first scene
/// opened, its game loaded. With none open before. On failure none is open, and the editor shows its
/// welcome.
fn openProjectNow(self: *Application, opened: Project.Opened) !void {
    var owned_opened = opened;
    errdefer owned_opened.deinit();
    const opened_paths = owned_opened.paths;
    const allocator = self.ctx.allocator;
    try self.ctx.assets.openRoot(opened_paths.assets_root);
    // The revision moved with the root: nothing of the old root is drawn, so nothing to rebuild.
    self.assets_revision = self.ctx.assets.revision();
    const registry_index = try RegistryIndex.read(allocator, self.ctx.io, opened_paths.registry_path);
    self.registry_index.deinit();
    self.registry_index = registry_index;
    errdefer {
        self.registry_index.deinit();
        self.registry_index = .empty(allocator);
    }
    self.registry_changed = self.readRegistryTime(opened_paths.registry_path);
    self.sources = .init(allocator, self.ctx.io, self.ctx.assets, &self.registry_index);
    errdefer self.sources.deinit();
    self.document = try self.makeDocument(self.findFirstScene(opened_paths), opened_paths.registry_path);
    errdefer self.destroyDocument(self.document);
    // Through what the document serves, as the game it plays will be: a 2D scene's maps being painted
    // are served as painted.
    self.owned = .init(allocator, self.servedBy(self.document));
    errdefer self.owned.deinit();
    const game_path = try std.fs.path.join(allocator, &.{ opened_paths.install_prefix, opened_paths.game_library });
    self.view2d.framed = false;
    self.view3d.framed = false;
    self.project.open = owned_opened;
    self.project.startWatching(self.ctx.io, &self.status);
    self.games = .init(allocator, self.ctx.io, game_path);
    self.games.current = self.games.loadBuilt(&self.status);
    self.recent_projects.remember(allocator, self.ctx.io, opened_paths.build_root);
    self.status.set("opened {s}: {s}", .{ opened_paths.name, self.scenePath() });
    self.settings.rememberScene(allocator, self.scenePath()) catch {};
    self.settings.save(allocator, self.ctx.io);
}

/// Close the project open, if one is: its game stopped and its library closed, everything that holds
/// one of its assets released — so another root can be served (`Assets.openRoot`) — and its parts gone.
fn closeProject(self: *Application) void {
    if (!self.isOpen()) return;
    const allocator = self.ctx.allocator;
    // Closed as it is: whatever would close the project asked about its unsaved edits first, and
    // "Don't save" means them too.
    self.closeRigNow();
    self.project.stopWatching();
    self.play.stop(allocator);
    self.games.deinit();
    self.clearConfirm();
    self.view2d.forgetBuilt();
    self.view3d.forgetBuilt();
    self.hierarchy_panel.deinit(allocator);
    self.hierarchy_panel = .{};
    self.asset_browser.deinit();
    self.asset_browser = .{};
    // The references before the edits they are served through.
    self.owned.deinit();
    if (self.prefab_document) |*prefab| prefab.deinit();
    self.prefab_document = null;
    self.scene_camera = null;
    self.prefab_change = null;
    self.forgetSceneChange();
    self.destroyDocument(self.document);
    self.sources.deinit();
    self.registry_index.deinit();
    self.registry_index = .empty(allocator);
    self.project.open.?.deinit();
    self.project.open = null;
}

/// A scene of either kind and the document for it — on the heap, so it stays where it is while the
/// application holds it — read from `path`, its kind its file's (`asset.scene.readFormat`).
fn makeDocument(self: *Application, path: []const u8, registry_path: []const u8) MakeDocumentError!Opened {
    const allocator = self.ctx.allocator;
    const format = format: {
        const bytes = try std.Io.Dir.cwd().readFileAlloc(self.ctx.io, path, allocator, .limited(asset_module.max_source_bytes));
        defer allocator.free(bytes);
        var arena: std.heap.ArenaAllocator = .init(allocator);
        defer arena.deinit();
        break :format try asset_module.scene.readFormat(arena.allocator(), bytes);
    };
    switch (format) {
        inline else => |kind| {
            const made = try allocator.create(document_file.Document(kind));
            errdefer allocator.destroy(made);
            try made.init(allocator, self.ctx.io, self.ctx.clipboard(), self.sources.assets(), &self.registry_index, registry_path, &self.status, path, .scene);
            return @unionInit(Opened, @tagName(kind), made);
        },
    }
}

/// What `makeDocument` fails with: the file read and its kind, and either kind's document made.
pub const MakeDocumentError = std.Io.Dir.ReadFileAllocError || asset_module.scene.ReadFormatError || Document2D.InitError || Document3D.InitError;

/// What opening a scene fails with: either kind's view made, out of memory among them. What cannot be
/// read is said in the status line.
pub const OpenSceneError = Document2D.ViewError || Document3D.ViewError;

fn destroyDocument(self: *Application, opened: Opened) void {
    switch (opened) {
        inline else => |document| {
            document.deinit();
            self.ctx.allocator.destroy(document);
        },
    }
}

/// What the editor's assets are served through for `opened`: a 2D scene's tile edits — the maps being
/// painted, and under them the animators being edited — or, for a 3D scene, the sources alone.
fn servedBy(self: *Application, opened: Opened) engine.Assets {
    return switch (opened) {
        .scene2d => |document| document.parts.tile_edits.assets(),
        .scene3d => self.sources.assets(),
    };
}

/// The scene file being edited.
pub fn scenePath(self: *const Application) [:0]const u8 {
    return switch (self.document) {
        inline else => |document| document.scene_path,
    };
}

/// The 2D scene being edited, or `null` while a 3D one is.
pub fn scene2d(self: *Application) ?*Document2D {
    return switch (self.document) {
        .scene2d => |document| document,
        .scene3d => null,
    };
}

/// Whether the scene being edited differs from what was last saved.
pub fn isSceneDirty(self: *const Application) bool {
    return switch (self.document) {
        inline else => |document| document.history.isDirty(),
    };
}

/// The scene to start a project on: the last one opened in it, while its file is there, or the
/// project's first scene (`project.zon`'s).
fn findFirstScene(self: *Application, project: Project.Paths) []const u8 {
    var recent = self.settings.findScenesIn(project.build_root);
    while (recent.next()) |scene| {
        std.Io.Dir.cwd().access(self.ctx.io, scene, .{}) catch continue;
        return scene;
    }
    return project.first_scene;
}

/// The open project's paths. Only while one is open.
pub fn paths(self: *const Application) Project.Paths {
    return self.project.open.?.paths;
}

/// A new, empty scene named `name`, registered and opened — asking first over unsaved edits
/// (`registering.createFile`).
pub fn createScene(self: *Application, name: []const u8, format: asset_module.scene.Format) OpenSceneError!void {
    var empty_2d: engine.scene2d.Scene2D = .init(self.ctx.allocator);
    defer empty_2d.deinit();
    var empty_3d: engine.scene3d.Scene3D = .init(self.ctx.allocator);
    defer empty_3d.deinit();
    const file: registering.File = switch (format) {
        .scene2d => .{ .scene2d = &empty_2d },
        .scene3d => .{ .scene3d = &empty_3d },
    };
    var source_buffer: [96]u8 = undefined;
    const made = registering.createFile(self.ctx.allocator, self.ctx.io, &self.status, &self.registry_index, self.paths().registry_path, &source_buffer, file, name) orelse return;
    try self.reloadRegistry();
    const path = try self.registry_index.makeSourcePath(self.ctx.allocator, made.source);
    defer self.ctx.allocator.free(path);
    try self.openScene(path, false);
}

/// A new prefab named `name`, holding a root alone, registered (`registering.createFile`) and opened
/// to edit over the scene, as Edit prefab opens one.
pub fn createPrefab(self: *Application, name: []const u8) engine.scene.storage.PutError!void {
    var file: engine.scene2d.Scene2D = .init(self.ctx.allocator);
    defer file.deinit();
    _ = try file.create(self.prefabRandom(), .{});
    var source_buffer: [96]u8 = undefined;
    const made = registering.createFile(self.ctx.allocator, self.ctx.io, &self.status, &self.registry_index, self.paths().registry_path, &source_buffer, .{ .prefab = &file }, name) orelse return;
    try self.reloadRegistry();
    self.openPrefab(made.handle.prefab, false);
}

/// A new animator named `name`, with nothing in it, registered (`registering.createFile`): edited in the
/// inspector of an entity whose Animation names it, where every animator is.
pub fn createAnimator(self: *Application, name: []const u8) std.mem.Allocator.Error!void {
    const empty: engine.animation.Animator = .{};
    var source_buffer: [96]u8 = undefined;
    const made = registering.createFile(self.ctx.allocator, self.ctx.io, &self.status, &self.registry_index, self.paths().registry_path, &source_buffer, .{ .animator = &empty }, name) orelse return;
    try self.reloadRegistry();
    self.status.set("made {s}: name it in an entity's Animation to edit it there", .{made.source});
}

/// The selected entity and everything under it as a prefab named `name` (`Parts2D.makePrefabFile`),
/// registered (`registering.createFile`), and the entity made its first instance in their place
/// (`Parts2D.replaceWithInstance`). An entity that is itself an instance would make a variant, which
/// is not built (the command is off for one).
pub fn saveAsPrefab(self: *Application, name: []const u8) Parts2D.PrefabFileError!void {
    // The command is a 2D scene's alone (`Spec.only_2d`).
    const document = self.scene2d() orelse return;
    const uuid = document.selection.primary orelse return;
    const tag = if (document.scene.get(uuid, .tag)) |t| t.text() else "the entity";
    var made = document.parts.makePrefabFile(&document.scene, document.prng.random(), uuid) catch |err| switch (err) {
        error.PrefabEmpty => return self.status.set("nothing to make a prefab of: it has only a tag, a place and a parent", .{}),
        else => return err,
    };
    defer made.file.deinit();
    _ = engine.scene2d.checkPrefab(self.ctx.allocator, &made.file) catch |err| return self.status.set("cannot make a prefab of it: {t}", .{err});
    var source_buffer: [96]u8 = undefined;
    const created = registering.createFile(self.ctx.allocator, self.ctx.io, &self.status, &self.registry_index, self.paths().registry_path, &source_buffer, .{ .prefab = &made.file }, name) orelse return;
    try self.reloadRegistry();
    try document.parts.replaceWithInstance(&document.scene, uuid, created.handle.prefab);
    if (made.under > 0) {
        self.status.set("saved {s} and {d} {s} under it as the prefab {s}: code naming them now names them through the prefab", .{ tag, made.under, Status.pluralize(made.under, "entity", "entities"), created.stem });
    } else self.status.set("saved {s} as the prefab {s}", .{ tag, created.stem });
}

/// Read the registry again, in place — everything that holds the index holds a pointer to this field —
/// so what was added, renamed or removed is listed now. The scenes and prefabs served from source are
/// found through it at their next load.
pub fn reloadRegistry(self: *Application) std.mem.Allocator.Error!void {
    const fresh = try RegistryIndex.read(self.ctx.allocator, self.ctx.io, self.paths().registry_path);
    self.registry_index.deinit();
    self.registry_index = fresh;
    self.registry_changed = self.readRegistryTime(self.paths().registry_path);
}

/// Once a second: the registry reread when its file changed — written by `asset-reg`, by hand, or by
/// a checkout.
fn watchRegistry(self: *Application) !void {
    const changed = self.readRegistryTime(self.paths().registry_path) orelse return;
    if (self.registry_changed) |seen| if (seen.nanoseconds == changed.nanoseconds) return;
    try self.reloadRegistry();
    self.status.set("the registry changed; reread", .{});
}

/// What was built from assets built again when the runtime reloaded them after a build (the editor
/// declares `reload_assets`): the drawing's quads and bodies, the parsed prefabs — and the game, if it
/// plays, started again, since a game builds its quads once, when it starts.
fn watchAssets(self: *Application) void {
    const revision = self.ctx.assets.revision();
    if (revision == self.assets_revision) return;
    self.assets_revision = revision;
    self.view2d.forgetBuilt();
    self.view3d.forgetBuilt();
    self.rig_view.forget();
    if (self.scene2d()) |document| document.parts.prefabs.forgetAll();
    if (self.play.isPlaying()) {
        self.stopPlay("the assets changed; playing again", .{});
        self.play.pending = .play;
    } else self.status.set("the assets changed; drawn again", .{});
}

/// Once a second: the game's library loaded again when it was built again — by the watcher keeping it
/// built (`Project.keepWatching`), or a build in a terminal — so the game's new code plays with the editor still open. The rebuilt library is loaded
/// before the running one goes, so one that cannot be loaded leaves the game as it was. While the game
/// plays, its code is swapped under its state when the state's layout and the declaration are the same
/// (`PlaySession.swap`), the old library kept until play stops; otherwise play starts again on the new
/// code, saying why. The edits, the history and the selection are never touched.
fn watchGame(self: *Application) void {
    const fresh = self.games.loadRebuilt(&self.status) orelse return;
    var old = self.games.replace(fresh);
    if (!self.play.isPlaying()) {
        if (old) |*library| library.unload(self.ctx.allocator, self.ctx.io);
        self.status.set("the game was rebuilt; reloaded", .{});
        return;
    }
    if (self.play.swap(fresh.api)) |_| {
        if (old) |library| self.games.retire(library) catch {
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

fn readRegistryTime(self: *Application, registry_path: []const u8) ?std.Io.Timestamp {
    const stat = std.Io.Dir.cwd().statFile(self.ctx.io, registry_path, .{}) catch return null;
    return stat.mtime;
}

/// Edit the scene at `path` — asking first while there are unsaved edits, unless that was `asked` —
/// framed afresh and remembered, from the next frame on (`applySceneChange`). Not while the game plays,
/// which may be playing this scene.
pub fn openScene(self: *Application, path: []const u8, asked: bool) std.mem.Allocator.Error!void {
    if (self.play.isPlaying()) {
        self.status.set("stop the game to open another scene", .{});
        return;
    }
    if (self.prefab_document != null) {
        self.status.set("go back to the scene to open another", .{});
        return;
    }
    if (self.isSceneDirty() and !asked) {
        self.clearConfirm();
        self.confirm = .{ .open = try self.ctx.allocator.dupeSentinel(u8, path, 0) };
        return;
    }
    const owned = try self.ctx.allocator.dupeSentinel(u8, path, 0);
    self.forgetSceneChange();
    self.scene_change = owned;
}

fn forgetSceneChange(self: *Application) void {
    if (self.scene_change) |path| self.ctx.allocator.free(path);
    self.scene_change = null;
}

/// The scene `openScene` asked for this frame, opened before the next reads the document.
fn applySceneChange(self: *Application) OpenSceneError!void {
    const path = self.scene_change orelse return;
    self.scene_change = null;
    defer self.ctx.allocator.free(path);
    // A scene of the open kind is opened in the document, which keeps what is its own — a 2D scene's
    // painted maps and edited animators; one of the other kind gets a document of its kind, made whole
    // before the old one goes.
    var arena: std.heap.ArenaAllocator = .init(self.ctx.allocator);
    defer arena.deinit();
    const bytes = std.Io.Dir.cwd().readFileAlloc(self.ctx.io, path, arena.allocator(), .limited(asset_module.max_source_bytes)) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => return self.status.set("cannot open {s}: {t}", .{ std.fs.path.basename(path), err }),
    };
    const format = asset_module.scene.readFormat(arena.allocator(), bytes) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => return self.status.set("cannot open {s}: {t}", .{ std.fs.path.basename(path), err }),
    };
    if (format == std.meta.activeTag(self.document)) {
        switch (self.document) {
            inline else => |document| try document.open(path),
        }
        // Opened only if the document now edits it: one that cannot be read leaves the old.
        if (!std.mem.eql(u8, self.scenePath(), path)) return;
    } else {
        const made = self.makeDocument(path, self.paths().registry_path) catch |err| switch (err) {
            error.OutOfMemory => |e| return e,
            else => return self.status.set("cannot open {s}: {t}", .{ std.fs.path.basename(path), err }),
        };
        self.replaceDocument(made);
        self.status.set("opened {s}", .{std.fs.path.basename(self.scenePath())});
    }
    self.view2d.framed = false;
    self.view3d.framed = false;
    try self.settings.rememberScene(self.ctx.allocator, self.scenePath());
    self.settings.save(self.ctx.allocator, self.ctx.io);
}

/// `made` the document edited, the old one gone, with what was built from or loaded through it: the
/// drawing's caches and the editor's references, then made again through the new one.
fn replaceDocument(self: *Application, made: Opened) void {
    self.view2d.forgetBuilt();
    self.view3d.forgetBuilt();
    // The references before the edits they are served through.
    self.owned.deinit();
    self.destroyDocument(self.document);
    self.document = made;
    self.owned = .init(self.ctx.allocator, self.servedBy(made));
}

/// Edit the project in `directory` instead, in this editor — built first if it never was — asking
/// first while there are unsaved edits, unless that was `asked`. Not while the game plays.
pub fn openProject(self: *Application, directory: []const u8, asked: bool) std.mem.Allocator.Error!void {
    if (self.isOpen() and self.play.isPlaying()) return self.status.set("stop the game to open another project", .{});
    if (!Project.isProject(self.ctx.io, directory)) return self.refuseNotAProject(directory);
    if (self.isOpen() and self.hasUnsavedEdits() and !asked) {
        self.clearConfirm();
        self.confirm = .{ .open_project = try self.ctx.allocator.dupeSentinel(u8, directory, 0) };
        return;
    }
    self.beginOpen(directory);
}

/// A project built to be opened: opened now, unless the one open has unsaved edits made since the
/// build began — then asked about first (`Confirm.switch_project`).
fn arrive(self: *Application, opened: Project.Opened) void {
    if (self.isOpen() and self.hasUnsavedEdits()) {
        if (self.built_to_open) |*waiting| waiting.deinit();
        self.built_to_open = opened;
        self.clearConfirm();
        self.confirm = .switch_project;
        return;
    }
    self.switchTo(opened);
}

/// Open the project waiting on the user's answer (`built_to_open`).
pub fn switchToBuilt(self: *Application) void {
    const opened = self.built_to_open orelse return;
    self.built_to_open = null;
    self.switchTo(opened);
}

/// Drop what was waiting on an answer, and what it owned.
pub fn clearConfirm(self: *Application) void {
    const pending = self.confirm orelse return;
    switch (pending) {
        .open, .open_project => |path| self.ctx.allocator.free(path),
        .switch_project => if (self.built_to_open) |*waiting| {
            waiting.deinit();
            self.built_to_open = null;
        },
        .quit, .revert, .open_prefab, .leave_prefab, .revert_rig, .close_rig, .open_rig => {},
    }
    self.confirm = null;
}

pub fn onDeinit(self: *Application) void {
    // The project's parts first — the game, which renders into the viewport's target and whose library
    // no pointer may outlive — then the builds and the game run as programs of their own: interrupted,
    // and waited for.
    self.closeProject();
    self.project.deinit(self.ctx.allocator);
    self.clearConfirm();
    if (self.built_to_open) |*waiting| waiting.deinit();
    self.recent_projects.deinit(self.ctx.allocator);
    self.rig_view.deinit();
    self.view3d.deinit();
    self.view2d.deinit();
    self.viewport.deinit();
    // Empty since `closeProject`, which left the panels a project fills empty too.
    self.registry_index.deinit();
    self.settings.deinit(self.ctx.allocator);
    // ImGui writes the layout file as it goes, so the path outlives the context.
    self.gui.destroy();
    if (self.ini_path) |path| self.ctx.allocator.free(path);
}

/// What a folder is picked for.
const FolderPurpose = enum {
    /// A project to open, the picker starting where the open project is.
    open_project,
    /// The project dialog's folder, the picker starting at what it holds.
    project_dialog,
};

/// The platform's folder picker, for `purpose`. Blocks until it is answered; canceled, nothing
/// changes.
fn runFolderPick(self: *Application, purpose: FolderPurpose) !void {
    const allocator = self.ctx.allocator;
    const start = switch (purpose) {
        .open_project => try allocator.dupeSentinel(u8, self.project.findNeighborFolder(), 0),
        .project_dialog => try allocator.dupeSentinel(u8, std.mem.sliceTo(&self.project_dialog.folder, 0), 0),
    };
    defer allocator.free(start);
    const chosen = file_dialog.pickFolder(allocator, if (start.len > 0) start else null) catch |err| {
        return self.status.set("cannot pick a folder: {t}", .{err});
    } orelse return;
    defer allocator.free(chosen);
    switch (purpose) {
        .open_project => try self.openProject(chosen, false),
        .project_dialog => self.project_dialog.setFolder(chosen),
    }
}

/// The editor reads its input through ImGui (`onEvent`), so the input it is handed goes unread.
pub fn onUpdate(self: *Application, input: engine.Input, time_step: std.Io.Duration) std.mem.Allocator.Error!application.Request {
    if (self.quit) return .quit;
    if (self.folder_pick) |purpose| {
        self.folder_pick = null;
        try self.runFolderPick(purpose);
    }
    // Between frames: opening a project replaces what the frame being built would draw.
    if (try self.project.poll(self.ctx.allocator, self.ctx.io, &self.status)) |event| switch (event) {
        .open => |opened| self.arrive(opened),
    };
    if (!self.isOpen()) return .none;
    self.project.keepWatching(self.ctx.io, &self.status);
    self.watchAssets();
    self.since_watched = .fromNanoseconds(self.since_watched.nanoseconds + time_step.nanoseconds);
    if (self.since_watched.nanoseconds >= std.Io.Duration.fromSeconds(1).nanoseconds) {
        self.since_watched = .zero;
        try self.watchRegistry();
        self.watchGame();
    }
    // Here, between frames, because a frame draws into the target it took: see `applyResize`.
    self.viewport.applyResize() catch |err| log.err("viewport: {t}", .{err});
    self.rig_view.applyResize() catch |err| log.err("rig view: {t}", .{err});
    // Between frames, where no gesture is open: a rig with a change no save holds is written once it
    // has had none for a moment.
    if (self.rig) |rig| try rig.tick(engine.utils.time.seconds(time_step));
    self.play.applyResizes();
    self.play.destroyKeptBus();
    if (self.play.pending) |transition| {
        self.play.pending = null;
        switch (transition) {
            .play => self.startPlay(input),
            .stop => self.stopPlay("stopped", .{}),
            .restart => {
                self.stopPlay("playing again", .{});
                self.startPlay(input);
            },
        }
    }

    if (self.play.isPlaying()) {
        const request = self.play.tick(time_step) catch |err| {
            const why = self.failureOf(err);
            log.err("game update failed: {s}", .{why});
            self.stopPlay("stopped: the game's update failed ({s})", .{why});
            return .none;
        };
        switch (request) {
            .none => {},
            .quit => self.stopPlay("stopped by the game", .{}),
            .capture => |capture| self.play.askCapture(capture),
        }
    }
    return .none;
}

pub fn onEvent(self: *Application, event: engine.WindowSystem.Event) error{}!void {
    self.gui.handleEvent(event);
    if (!self.isOpen()) {
        if (event == .window_quit) self.quit = true;
        return;
    }
    // Not `Gui.captures`: with the scene in a window of the UI, ImGui wants the keyboard whenever that
    // window is focused, and would keep every key from the game. The game has the keyboard while one of
    // its viewports is focused and the pointer while one is hovered — last frame's, since events arrive
    // before this frame's UI is built (`PlaySession.route`).
    self.play.route(event);
    switch (event) {
        // Not at once with unsaved edits: closing is only a request (`on_close = .ask`), and the editor
        // answers it once the user has (`menus.showConfirmDialog`).
        .window_quit => if (self.hasUnsavedEdits()) {
            self.confirm = .quit;
        } else {
            self.quit = true;
        },
        else => {},
    }
}

pub fn onRender(self: *Application, frame: engine.rendering.Frame, step_fraction: f32) RenderError!void {
    // The game's frame a capture copied last time, submitted by now, before this one records.
    self.play.finishCapture(self.ctx.io);
    const now = std.Io.Timestamp.now(self.ctx.io, .awake);
    if (self.last_frame) |last| self.dt = std.math.clamp(engine.utils.time.seconds(last.durationTo(now)), 1e-3, 0.1);
    self.last_frame = now;
    try self.gui.newFrame(self.dt);
    // A frame that fails is ended unrendered: ImGui's next `newFrame` asserts on one left open.
    errdefer ig.endFrame();
    if (!self.isOpen()) {
        try welcome.show(self);
        try self.project_dialog.show(self);
        return self.gui.render(frame);
    }
    imgui.gizmo.beginFrame();
    try self.applyPrefabChange();
    try self.applySceneChange();
    try self.applyRigChange();
    if (self.rig) |rig| try rig.beginEdit();
    const editing_document = self.editing();
    // The animators the scene's sprites are drawn by, read before the session that may edit one: from
    // the scene as last drawn, so one first drawn this frame is read at the next.
    if (self.scene2d()) |document| try document.parts.seedAnimators();
    // Every edit this frame — and on until no widget is held — is one session of the history.
    switch (editing_document) {
        inline else => |document| try document.beginEdit(),
    }
    // What each command can do this frame, found once, then the keys pressed: asked, and run with
    // whatever the menus and panels ask once they are drawn.
    self.commands.refresh(self);
    self.commands.readKeys(self);
    try menus.showMenuBar(self);
    // The bars before the dockspace, which fills what they leave of the window.
    menus.showToolbar(self);
    menus.showStatusBar(self);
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
    switch (editing_document) {
        .scene2d => |document| {
            try document.refreshView();
            try document.parts.seedTilemaps();
        },
        .scene3d => |document| try document.refreshView(),
    }
    // The frame after the default layout is built, the panels declared `front` are focused.
    const bringing_front = self.bring_front == 1;
    if (self.bring_front > 0) self.bring_front -= 1;
    for (std.enums.values(panels.Id)) |id| {
        const open = self.settings.open.getPtr(id);
        if (!open.*) continue;
        if (panels.panel(id).rig and self.rig == null) continue;
        if (bringing_front and panels.panel(id).front) ig.setNextWindowFocus();
        try self.showPanel(id, open);
        // Closed by its own button: remembered.
        if (!open.*) self.settings.save(self.ctx.allocator, self.ctx.io);
    }
    try menus.showConfirmDialog(self);
    try self.palette.show(self);
    try self.naming.show(self);
    try self.project_dialog.show(self);
    if (self.show_demo) ig.showDemoWindow(&self.show_demo);
    self.play.showPanels(self.gui);
    try self.commands.runAsked(self);
    // The rig's edits carried on — sides linked, shapes kept with their bones — and committed as the
    // scene's are, once nothing is held: a drag in its view included.
    if (self.rig) |rig| {
        try rig.followEdits();
        if (!ig.isAnyItemActive() and !self.rig_view.isDragging()) try rig.commitEdit();
    }
    // Fitted bodies after everything that edits, so one that follows its shape is part of the edit's
    // undo step.
    switch (editing_document) {
        inline else => |document| document.refitBodies(&self.owned),
    }

    // A gesture ends when nothing is held — no widget, no handle: a drag is one step back, not one per
    // frame. ImGuizmo is not an ImGui item, so its drag is asked about separately.
    if (!ig.isAnyItemActive() and !imgui.gizmo.isUsing()) switch (editing_document) {
        inline else => |document| try document.commitEdit(),
    };

    if (self.play.isPlaying()) {
        // The game draws itself, through its own camera, into its canvases — the viewport and any panels.
        // The authored scene and its overlays wait until play stops.
        self.play.render(frame, step_fraction) catch |err| {
            const why = self.failureOf(err);
            log.err("game render failed: {s}", .{why});
            self.status.set("stopping: the game's render failed ({s})", .{why});
            self.play.pending = .stop;
        };
    } else switch (self.editing()) {
        inline else => |_, format| try self.view(format).render(frame),
    }
    if (self.rig != null and self.settings.open.get(.rig)) try self.rig_view.render(frame);
    try self.gui.render(frame);
}

/// Draw the panel `id`: the one place each panel is called, with what it takes. A new panel is its file,
/// its entry in `panels` and an arm here.
fn showPanel(self: *Application, id: panels.Id, open: *bool) !void {
    try self.showPanelOnly(id, open);
    // Which document is in front follows the panel that took the focus: one of the scene's, or the rig's
    // (which says so itself, from inside its window). A menu, a popup or the palette is no panel, and
    // leaves it as it was.
    if (id != .rig and open.* and panels.panel(id).document != null) {
        // Appended to the window just drawn, which is how ImGui answers for a window not current.
        _ = ig.begin(panels.title(id), null, .{});
        const focused = ig.isWindowFocused(.{ .child_windows = true });
        ig.end();
        if (focused) self.rig_front = panels.followFocus(self.rig_front, id);
    }
}

fn showPanelOnly(self: *Application, id: panels.Id, open: *bool) !void {
    switch (id) {
        .hierarchy => switch (self.editing()) {
            inline else => |document, format| try self.hierarchy_panel.show(format, document, &self.commands, &self.registry_index, open),
        },
        .inspector => switch (self.editing()) {
            inline else => |document, format| if (self.inspector.show(self.gui, format, document, &self.view2d, &self.view3d, &self.registry_index, &self.owned, if (self.games.current) |library| library.api.game_components else null, open)) |request| switch (request) {
                .edit_prefab => |handle| self.openPrefab(handle, false),
            },
        },
        .assets => if (try self.asset_browser.show(self.ctx.allocator, self.ctx.io, self.paths().registry_path, &self.registry_index, &self.commands, &self.owned, self.ctx.audio(), self.gui, open)) |request| switch (request) {
            .open_scene => |scene| {
                const path = try self.registry_index.makeSourcePath(self.ctx.allocator, scene.source_path);
                defer self.ctx.allocator.free(path);
                try self.openScene(path, false);
            },
            .edit_prefab => |prefab| self.openPrefab(prefab.handle, false),
            .edit_rig => |rig| try self.openRig(rig.handle, false),
            .register => |file| {
                _ = registering.register(self.ctx.allocator, self.ctx.io, &self.status, self.paths().registry_path, file.name, file.source_path, file.metadata) orelse return;
                try self.reloadRegistry();
                self.asset_browser.rescan();
            },
        },
        .log => self.log_panel.show(self.ctx.io, open),
        .viewport => switch (self.editing()) {
            inline else => |document, format| try self.view(format).showWindow(self.gui, document, &self.owned, &self.registry_index, self.dt, self.play.isPlaying()),
        },
        .rig => {
            const rig = self.rig.?; // shown only while one is open
            try self.rig_panel.show(self.gui, rig, &self.rig_view, &self.commands, &self.registry_index, &self.owned, self.dt, open);
            if (self.rig_panel.focused) self.rig_front = panels.followFocus(self.rig_front, .rig);
            // Closed by its own button: the rig goes with it, saved first.
            if (!open.*) {
                open.* = true;
                try self.closeRig(false);
            }
        },
    }
}

/// A document of either kind, by the format of its scene's file — each on the heap, so a scene of the
/// other kind is opened whole before the old one goes (`openScene`), and nothing points into a union.
/// The view of a scene of `format`: what draws, frames and picks a document of that kind.
pub fn view(self: *Application, comptime format: asset_module.scene.Format) switch (format) {
    .scene2d => *SceneView2D,
    .scene3d => *SceneView3D,
} {
    return switch (format) {
        .scene2d => &self.view2d,
        .scene3d => &self.view3d,
    };
}

pub const Opened = union(asset_module.scene.Format) {
    scene2d: *Document2D,
    scene3d: *Document3D,
};

/// What is edited: the prefab open over the scene, or the scene.
pub fn editing(self: *Application) Opened {
    if (self.prefab_document) |*prefab| return .{ .scene2d = prefab };
    return self.document;
}

/// Whether anything open has edits not saved: the scene, a prefab over it, or the rig.
pub fn hasUnsavedEdits(self: *Application) bool {
    if (self.prefab_document) |*prefab| if (prefab.history.isDirty()) return true;
    if (self.rig) |rig| if (rig.isDirty()) return true;
    return self.isSceneDirty();
}

/// Everything open with unsaved edits, named in a sentence — "the rig chibi, lamp.json and cove.json"
/// — in `buffer`.
pub fn describeUnsaved(self: *Application, buffer: []u8) [:0]const u8 {
    var names: [3][]const u8 = undefined;
    var count: usize = 0;
    var rig_buffer: [96]u8 = undefined;
    if (self.rig) |rig| if (rig.isDirty()) {
        names[count] = std.fmt.bufPrint(&rig_buffer, "the rig {s}", .{rig.findName()}) catch rig.findName();
        count += 1;
    };
    if (self.prefab_document) |*prefab| if (prefab.history.isDirty()) {
        names[count] = prefab.findName();
        count += 1;
    };
    if (self.isSceneDirty()) {
        names[count] = std.fs.path.basename(self.scenePath());
        count += 1;
    }
    var writer: std.Io.Writer = .fixed(buffer[0 .. buffer.len - 1]);
    for (names[0..count], 0..) |name, index| {
        const joint = if (index == 0) "" else if (index + 1 == count) " and " else ", ";
        writer.print("{s}{s}", .{ joint, name }) catch break;
    }
    if (count == 0) writer.writeAll("what is open") catch {};
    buffer[writer.end] = 0;
    return buffer[0..writer.end :0];
}

/// Save everything open with unsaved edits — the rig, the prefab over the scene, then the scene — for
/// closing.
pub fn saveAll(self: *Application) std.mem.Allocator.Error!void {
    if (self.rig) |rig| if (rig.isDirty()) {
        _ = try rig.save();
    };
    if (self.prefab_document) |*prefab| if (prefab.history.isDirty()) try prefab.save();
    switch (self.document) {
        inline else => |document| if (document.history.isDirty()) try document.save(),
    }
}

/// Edit the rig `handle` in the Rig tab, from the top of the next frame (`applyRigChange`). The rig open
/// is saved first; one whose changes the engine would refuse is asked about, unless that was `asked`.
pub fn openRig(self: *Application, handle: asset_module.RigHandle, asked: bool) std.mem.Allocator.Error!void {
    if (self.rig) |rig| {
        if (rig.handle.eql(handle)) {
            self.settings.open.set(.rig, true);
            ig.setWindowFocusStr(panels.title(.rig));
            return;
        }
        if (rig.isDirty() and !asked and !try rig.save()) {
            self.clearConfirm();
            self.confirm = .{ .open_rig = handle };
            return;
        }
    }
    self.rig_change = .{ .open = handle };
}

/// Close the rig open, from the top of the next frame, saved first; one whose changes the engine would
/// refuse is asked about, unless that was `asked`.
pub fn closeRig(self: *Application, asked: bool) std.mem.Allocator.Error!void {
    const rig = self.rig orelse return;
    if (rig.isDirty() and !asked and !try rig.save()) {
        self.clearConfirm();
        self.confirm = .close_rig;
        return;
    }
    self.rig_change = .close;
}

/// The rig asked for opened, or the one open closed, before the frame's session begins.
fn applyRigChange(self: *Application) std.mem.Allocator.Error!void {
    const change = self.rig_change orelse return;
    self.rig_change = null;
    switch (change) {
        .close => {
            const name = if (self.rig) |rig| rig.findName() else return;
            self.status.set("closed the rig {s}", .{name});
            self.closeRigNow();
        },
        .open => |handle| {
            const entry = RegistryIndex.find(RegistryIndex.Rig, self.registry_index.rigs, handle) orelse return self.status.set("cannot edit rig {f}: the registry does not name it", .{handle});
            const path = try self.registry_index.makeSourcePath(self.ctx.allocator, entry.source_path);
            defer self.ctx.allocator.free(path);
            const made = try self.ctx.allocator.create(RigDocument);
            errdefer self.ctx.allocator.destroy(made);
            made.init(self.ctx.allocator, self.ctx.io, &self.status, path, handle) catch |err| switch (err) {
                error.OutOfMemory => |e| return e,
                else => {
                    self.ctx.allocator.destroy(made);
                    return self.status.set("cannot edit {s}: {t}", .{ entry.name, err });
                },
            };
            self.closeRigNow();
            self.rig = made;
            self.rig_view.reset();
            self.settings.open.set(.rig, true);
            ig.setWindowFocusStr(panels.title(.rig));
            self.rig_front = true;
            self.status.set("editing the rig {s}: saved two seconds after each change", .{entry.name});
        },
    }
}

/// The rig open closed at once, its edits as they are, and what showed it forgotten.
fn closeRigNow(self: *Application) void {
    const rig = self.rig orelse return;
    self.rig_view.reset();
    rig.deinit();
    self.ctx.allocator.destroy(rig);
    self.rig = null;
    self.rig_front = false;
    self.rig_change = null;
}

/// A new rig named `name` — the starter, a small side-view skeleton in shapes — registered
/// (`registering.createFile`) and opened in the Rig tab.
pub fn createRig(self: *Application, name: []const u8) std.mem.Allocator.Error!void {
    var source_buffer: [96]u8 = undefined;
    const made = registering.createFile(self.ctx.allocator, self.ctx.io, &self.status, &self.registry_index, self.paths().registry_path, &source_buffer, .{ .rig = &starter.rig }, name) orelse return;
    try self.reloadRegistry();
    try self.openRig(made.handle.rig, false);
}

/// A random source for a prefab file made new: the scene's.
fn prefabRandom(self: *Application) std.Random {
    return switch (self.document) {
        inline else => |document| document.prng.random(),
    };
}

/// Edit the prefab `handle` over the scene — asking first while a prefab open has unsaved edits, unless
/// that was `asked`. Not while the game plays, whose view the viewport is.
pub fn openPrefab(self: *Application, handle: engine.asset.PrefabHandle, asked: bool) void {
    if (self.play.isPlaying()) return self.status.set("stop the game to edit a prefab", .{});
    // A prefab is a 2D scene's, edited over one.
    if (self.scene2d() == null) return self.status.set("a prefab is edited over a 2D scene", .{});
    if (self.prefab_document) |*open| {
        if (open.parts.role.prefab.eql(handle)) return;
        if (open.history.isDirty() and !asked) {
            self.clearConfirm();
            self.confirm = .{ .open_prefab = handle };
            return;
        }
    }
    self.prefab_change = .{ .open = handle };
}

/// Back to the scene from the prefab over it — asking first while the prefab has unsaved edits, unless
/// that was `asked`.
pub fn leavePrefab(self: *Application, asked: bool) void {
    const open = if (self.prefab_document) |*prefab| prefab else return;
    if (open.history.isDirty() and !asked) {
        self.clearConfirm();
        self.confirm = .leave_prefab;
        return;
    }
    self.prefab_change = .leave;
}

/// The prefab change asked for, done before the frame's history session begins: the prefab open, if
/// any, closed — its unsaved edits dropped, the asking done — and the scene's cache told it may have
/// changed, so its instances show the file as saved; then the scene's camera put back, or the new
/// prefab opened.
fn applyPrefabChange(self: *Application) !void {
    const change = self.prefab_change orelse return;
    self.prefab_change = null;
    if (self.prefab_document) |*open| {
        if (self.scene2d()) |document| document.parts.prefabs.forget(open.parts.role.prefab);
        open.deinit();
        self.prefab_document = null;
    }
    switch (change) {
        .leave => {
            self.restoreSceneCamera();
            self.status.set("back to {s}", .{std.fs.path.basename(self.scenePath())});
        },
        .open => |handle| self.openPrefabNow(handle),
    }
}

/// Open the prefab `handle` over the scene, its file read from source and framed; the scene's camera
/// kept for Back. One that cannot be read leaves the scene in front, with why in the status line.
fn openPrefabNow(self: *Application, handle: engine.asset.PrefabHandle) void {
    const entry = RegistryIndex.find(RegistryIndex.Prefab, self.registry_index.prefabs, handle) orelse {
        self.restoreSceneCamera();
        return self.status.set("cannot edit prefab {f}: the registry does not name it", .{handle});
    };
    const path = self.registry_index.makeSourcePath(self.ctx.allocator, entry.source_path) catch |err| {
        self.restoreSceneCamera();
        return self.status.set("cannot edit {s}: {t}", .{ entry.name, err });
    };
    defer self.ctx.allocator.free(path);
    self.prefab_document = @as(Document2D, undefined);
    self.prefab_document.?.init(self.ctx.allocator, self.ctx.io, self.ctx.clipboard(), self.sources.assets(), &self.registry_index, self.paths().registry_path, &self.status, path, .{ .prefab = handle }) catch |err| {
        self.prefab_document = null;
        self.restoreSceneCamera();
        return self.status.set("cannot edit {s}: {t}", .{ entry.name, err });
    };
    if (self.scene_camera == null) self.scene_camera = self.view2d.camera;
    self.view2d.framed = false;
    self.view3d.framed = false;
    self.status.set("editing prefab {s}: every instance follows when it is saved", .{entry.name});
}

/// The scene's view as it was before a prefab was opened over it.
fn restoreSceneCamera(self: *Application) void {
    const camera = self.scene_camera orelse return;
    self.view2d.camera = camera;
    self.view2d.framed = true;
    self.scene_camera = null;
}

/// Start the game on the scene being edited, served as its asset with its unsaved edits
/// (`PlaySession.start`), and the maps being painted served as painted. The pads `input` has connected
/// are the game's from its start.
fn startPlay(self: *Application, input: engine.Input) void {
    var diagnostics: engine.scene.storage.Diagnostics = .{};
    const game = if (self.games.current) |*game| game else return self.status.set("no game to play yet: it plays once its build finishes, and the Log has why it has not", .{});
    const scene = self.findEditedScene() catch |err| {
        return self.status.set("cannot play: finding {s} in the registry: {t}", .{ std.fs.path.basename(self.scenePath()), err });
    };
    const started = switch (self.document) {
        inline else => |document| self.play.start(self.ctx, input, game.api, self.servedBy(self.document), &self.viewport, self.gui.canvasFormat(), @TypeOf(document.scene), &document.scene, scene, &diagnostics),
    };
    started catch |err| {
        if (err == error.SceneUnregistered) return self.status.set("cannot play: the game starts on the scene it is handed, and {s} is not in the registry; register it from the Assets panel", .{std.fs.path.basename(self.scenePath())});
        self.status.set("cannot play: {s} {f}", .{ self.failureOf(err), diagnostics });
        return;
    };
    if (scene == null) log.warn("{s} is not in the registry; its unsaved edits do not reach the game", .{self.scenePath()});
    if (self.play_again) |why| {
        self.status.set("playing again from the start: {s}", .{why});
        self.play_again = null;
    } else self.status.set("playing", .{});
}

/// The scene being edited as the registry names it — what the game starts on, and what serves it the
/// edits — or `null` when the registry has no entry for its file.
fn findEditedScene(self: *Application) !?engine.asset.SceneHandle {
    const entry = try self.registry_index.findBySource(RegistryIndex.Scene, self.ctx.allocator, self.registry_index.scenes, self.scenePath()) orelse return null;
    return entry.handle;
}

/// Why play failed: the game's own error by name, when the game failed, or the editor's.
fn failureOf(self: *Application, err: anyerror) []const u8 {
    if (err == error.GameFailed) if (self.play.failure) |*failure| return failure.text();
    return @errorName(err);
}

fn stopPlay(self: *Application, comptime format: []const u8, args: anytype) void {
    if (!self.play.isPlaying()) return;
    self.play.stop(self.ctx.allocator);
    self.games.releaseRetired();
    self.status.set(format, args);
}

/// Play or stop, at the next `onUpdate` (`PlaySession.pending`).
pub fn togglePlay(self: *Application) void {
    self.play.pending = if (self.play.isPlaying()) .stop else .play;
}

/// Stop and play again at the next `onUpdate`: the game's state from its start, on its current code —
/// for when a code reload kept a state the new code no longer means the same way.
pub fn restartPlay(self: *Application) void {
    if (self.play.isPlaying()) self.play.pending = .restart;
}

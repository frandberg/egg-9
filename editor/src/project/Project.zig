//! The project this editor was built for, and what the editor does with it: builds its game, runs the
//! game as its own program, exports it, and makes a new project. Each is `zig build` in the project's
//! build root as a child process (`Process`), so the editor stays responsive and the build's lines reach
//! the Log as they come.
//!
//! **One build at a time, and the game apart from it.** A build is refused while one runs. A build is
//! the game's own steps — its `install-<name>`, its library and the editor's assets (`buildCommand`) —
//! never `install`, which would rebuild the editor running it. Run is that build, then the game's
//! executable started directly, never through `zig build run`, so Stop's interrupt reaches the game
//! rather than a build runner (root `CLAUDE.md`, smoke tests).
//!
//! **Where everything is comes from the build** (`editor/build.zig`): the build root, the game's
//! install step and executable, egg-9's root and the `zig` that built the editor — so a build from the
//! editor is the one a terminal in the project would run.

const std = @import("std");
const builtin = @import("builtin");
const options = @import("editor_options");
const Status = @import("../ui/Status.zig");
const Process = @import("Process.zig");

const log = std.log.scoped(.editor);

const Project = @This();

paths: Paths,
/// The build running now, if any.
build: Process = .{ .source = .build },
/// The game, run as its own program, while it runs.
game: Process = .{ .source = .game },
/// What follows the build running now, if it succeeds.
then: Then = .nothing,
/// The project made or opened last, in an editor of its own: its directory, owned.
opened: ?[]u8 = null,
/// Whether the editor being started is this one's replacement — a project opened — rather than a new
/// project's beside it.
replacing: bool = false,
/// `paths.install_prefix`, when it was found rather than built in.
owned_prefix: ?[]u8 = null,

/// The project as this editor was built for it, building into the prefix the editor was installed into.
pub fn init(allocator: std.mem.Allocator, io: std.Io) Project {
    const fallback = options.build_root ++ "/zig-out";
    if (!options.installed_by_default) return .{ .paths = .built(fallback) };
    // `<prefix>/bin/<editor>`, as a default install lays it out.
    const prefix = findPrefix(allocator, io) catch |err| {
        log.warn("cannot find where the editor is installed ({t}); building into {s}", .{ err, fallback });
        return .{ .paths = .built(fallback) };
    };
    return .{ .paths = .built(prefix), .owned_prefix = prefix };
}

fn findPrefix(allocator: std.mem.Allocator, io: std.Io) ![]u8 {
    const bin = try std.process.executableDirPathAlloc(io, allocator);
    defer allocator.free(bin);
    return allocator.dupe(u8, std.fs.path.dirname(bin) orelse return error.FileNotFound);
}

/// Where the project and its tools are, absolute.
pub const Paths = struct {
    /// The game's name: its executable's and its editor's.
    name: [:0]const u8,
    /// Where `zig build` runs: the project's own directory.
    build_root: [:0]const u8,
    /// Where the editor's builds install: where the editor itself was installed, found from its own
    /// executable — a build script cannot know the prefix in Zig 0.17 — or, for an editor installed
    /// packaged, the build root's own `zig-out`.
    install_prefix: []const u8,
    /// The step installing the game alone, with its assets.
    game_install_step: [:0]const u8,
    /// The step installing the editor's own assets alone, for a default install: run with every build,
    /// so the editor reloads what the build changed (`Declaration.reload_assets`). `null` for a
    /// packaged editor, whose assets are inside it.
    editor_assets_step: ?[:0]const u8,
    /// The game's executable, from the install prefix.
    game_executable: [:0]const u8,
    /// The game as a library, from the install prefix: what Play loads, and reloads when it changes.
    game_library: [:0]const u8,
    /// egg-9's root, where `zig build new-project` runs.
    engine_root: [:0]const u8,
    /// The `zig` that built the editor.
    zig: [:0]const u8,
    /// The project's registry, absolute: where its assets are named and their sources found.
    registry_path: [:0]const u8,
    /// The scene the editor opens the first time, absolute: `project.zon`'s.
    first_scene: [:0]const u8,

    /// What this build of the editor was told, installed into `install_prefix`.
    fn built(install_prefix: []const u8) Paths {
        return .{
            .name = options.project_name,
            .build_root = options.build_root,
            .install_prefix = install_prefix,
            .game_install_step = options.game_install_step,
            .editor_assets_step = if (options.installed_by_default) "install-Editor-assets" else null,
            .game_executable = options.game_executable,
            .game_library = options.game_library,
            .engine_root = options.engine_root,
            .zig = options.zig_exe,
            .registry_path = options.registry_path,
            .first_scene = options.scene_path,
        };
    }
};

/// What a build is for: what to do once it succeeds.
pub const Then = union(enum) {
    nothing,
    /// Start the game it built.
    run,
    /// Say where the export went: the folder, owned.
    exported: []u8,
    /// Build the editor of the project it made: its directory, owned.
    build_project_editor: []u8,
    /// Start the editor it built, of the project in this directory, owned.
    open_project: []u8,
};

/// How an exported game is packaged: portable, or on macOS `dist`, with MoltenVK in the bundle.
pub const ExportKind = enum { portable, dist };

/// Something the application acts on, from `poll`.
pub const Event = enum {
    /// A new project's editor was started (`opened`); offer to close this one.
    project_made,
    /// The editor of the project opened was started (`opened`): this one closes.
    project_opened,
};

/// Stop what runs, waiting for it: a build, the game.
pub fn deinit(self: *Project, allocator: std.mem.Allocator) void {
    self.build.stop();
    self.game.stop();
    freeThen(allocator, self.then);
    self.then = .nothing;
    if (self.opened) |folder| allocator.free(folder);
    if (self.owned_prefix) |prefix| allocator.free(prefix);
}

fn freeThen(allocator: std.mem.Allocator, then: Then) void {
    switch (then) {
        .exported, .build_project_editor, .open_project => |owned| allocator.free(owned),
        .nothing, .run => {},
    }
}

pub fn isBuilding(self: *const Project) bool {
    return self.build.isRunning();
}

pub fn isGameRunning(self: *const Project) bool {
    return self.game.isRunning();
}

/// Start a build, then do `then` (owned from here) if it succeeds.
fn startBuild(self: *Project, allocator: std.mem.Allocator, io: std.Io, status: *Status, argv: []const []const u8, cwd: []const u8, then: Then, what: []const u8) void {
    if (self.isBuilding()) {
        freeThen(allocator, then);
        return status.set("a build is already running", .{});
    }
    self.build.start(io, argv, cwd) catch |err| {
        freeThen(allocator, then);
        return status.set("cannot start {s}: {t}", .{ what, err });
    };
    self.then = then;
    status.set("{s}…", .{what});
}

/// Build the game: its install step, with its assets.
pub fn buildGame(self: *Project, allocator: std.mem.Allocator, io: std.Io, status: *Status) void {
    var argv: [8][]const u8 = undefined;
    self.startBuild(allocator, io, status, buildCommand(self.paths, &argv), self.paths.build_root, .nothing, "building");
}

/// Run the game as its own program, built first; stop it while it runs.
pub fn runGame(self: *Project, allocator: std.mem.Allocator, io: std.Io, status: *Status) void {
    if (self.isGameRunning()) {
        self.game.interrupt();
        status.set("stopping the game", .{});
        return;
    }
    var argv: [8][]const u8 = undefined;
    self.startBuild(allocator, io, status, buildCommand(self.paths, &argv), self.paths.build_root, .run, "building to run");
}

/// Package the game to ship into `folder`.
pub fn exportGame(self: *Project, allocator: std.mem.Allocator, io: std.Io, status: *Status, folder: []const u8, kind: ExportKind) !void {
    var argv: [8][]const u8 = undefined;
    var kind_flag: [32]u8 = undefined;
    const owned = try allocator.dupe(u8, folder);
    self.startBuild(allocator, io, status, exportCommand(self.paths, &argv, folder, kind, &kind_flag), self.paths.build_root, .{ .exported = owned }, "exporting");
}

/// Make a project named `name` in `folder`, build its editor, and start it: three steps, each waiting
/// on the one before, so a failure at any of them is in the Log rather than in a program nobody sees.
pub fn createProject(self: *Project, allocator: std.mem.Allocator, io: std.Io, status: *Status, folder: []const u8, name: []const u8) !void {
    var argv: [8][]const u8 = undefined;
    var name_flag: [96]u8 = undefined;
    const owned = try allocator.dupe(u8, folder);
    const command = newProjectCommand(self.paths, &argv, folder, name, &name_flag) catch {
        allocator.free(owned);
        return status.set("the name is too long", .{});
    };
    self.replacing = false;
    self.startBuild(allocator, io, status, command, self.paths.engine_root, .{ .build_project_editor = owned }, "making the project");
}

/// Build the editor of the project in `folder` and start it in this one's place: what File → Open
/// project does, once unsaved edits have been asked about. The same two steps as a new project's last.
pub fn openProject(self: *Project, allocator: std.mem.Allocator, io: std.Io, status: *Status, folder: []const u8) !void {
    var argv: [8][]const u8 = undefined;
    const prefix = try std.fs.path.join(allocator, &.{ folder, "zig-out" });
    defer allocator.free(prefix);
    const owned = try allocator.dupe(u8, folder);
    self.replacing = true;
    self.startBuild(allocator, io, status, projectEditorCommand(self.paths, &argv, prefix), folder, .{ .open_project = owned }, "building the project's editor");
}

/// Once an update: a build or a game that ended said so, and what follows a build done.
pub fn poll(self: *Project, allocator: std.mem.Allocator, io: std.Io, status: *Status) !?Event {
    if (self.game.collect()) |end| reportGame(status, end);
    const end = self.build.collect() orelse return null;
    var then = self.then;
    self.then = .nothing;
    defer freeThen(allocator, then);
    if (!end.succeeded()) {
        reportFailedBuild(status, end);
        return null;
    }
    switch (then) {
        .nothing => status.set("built {s}", .{self.paths.name}),
        .run => {
            const executable = try std.fs.path.join(allocator, &.{ self.paths.install_prefix, self.paths.game_executable });
            defer allocator.free(executable);
            self.game.start(io, &.{executable}, self.paths.build_root) catch |err| {
                status.set("cannot run {s}: {t}", .{ executable, err });
                return null;
            };
            status.set("running {s}", .{self.paths.name});
        },
        .exported => |folder| status.set("exported {s} to {s}", .{ self.paths.name, folder }),
        .build_project_editor => |folder| {
            var argv: [8][]const u8 = undefined;
            const prefix = try std.fs.path.join(allocator, &.{ folder, "zig-out" });
            defer allocator.free(prefix);
            // Handed on: freed when that build ends.
            then = .nothing;
            self.startBuild(allocator, io, status, projectEditorCommand(self.paths, &argv, prefix), folder, .{ .open_project = folder }, "made the project; building its editor");
        },
        .open_project => |folder| {
            const executable = try std.fs.path.join(allocator, &.{ folder, "zig-out", "bin", editor_executable });
            defer allocator.free(executable);
            launch(io, executable, folder) catch |err| {
                status.set("built the project's editor, but cannot start it: {t}", .{err});
                return null;
            };
            status.set("the editor of {s} is starting", .{folder});
            if (self.opened) |previous| allocator.free(previous);
            self.opened = folder;
            then = .nothing;
            return if (self.replacing) .project_opened else .project_made;
        },
    }
    return null;
}

fn reportFailedBuild(status: *Status, end: Process.End) void {
    switch (end) {
        .ended => |term| switch (term) {
            .exited => |code| status.set("the build failed (exit {d}); the Log has why", .{code}),
            .signal => status.set("the build was stopped", .{}),
            else => status.set("the build ended abnormally", .{}),
        },
        .failed => |err| status.set("the build could not be watched: {t}", .{err}),
    }
}

fn reportGame(status: *Status, end: Process.End) void {
    switch (end) {
        .ended => |term| switch (term) {
            .exited => |code| if (code == 0) status.set("the game ended", .{}) else status.set("the game ended with status {d}; the Log has why", .{code}),
            .signal => status.set("the game was stopped", .{}),
            else => status.set("the game ended abnormally", .{}),
        },
        .failed => |err| status.set("the game could not be watched: {t}", .{err}),
    }
}

/// What a project's editor is installed as (`editor/build.zig`).
const editor_executable = if (builtin.os.tag == .windows) "Editor.exe" else "Editor";

/// `executable` started in `cwd` and left running on its own: another editor is its own program,
/// which outlives this one — its own process group, so this one's interrupt is not its.
fn launch(io: std.Io, executable: []const u8, cwd: []const u8) !void {
    _ = try std.process.spawn(io, .{
        .argv = &.{executable},
        .cwd = .{ .path = cwd },
        .stdin = .ignore,
        .pgid = if (builtin.os.tag == .windows) null else 0,
    });
}

/// `zig build install-Editor --prefix <prefix>`: a project's editor alone, in the project.
fn projectEditorCommand(paths: Paths, argv: *[8][]const u8, prefix: []const u8) []const []const u8 {
    argv[0..5].* = .{ paths.zig, "build", "install-Editor", "--prefix", prefix };
    return argv[0..5];
}

/// `zig build install-<name> game-library install-Editor-assets --prefix <prefix>`: the game and its
/// assets, the game as the library Play loads, and the editor's own assets, where the editor was
/// installed.
fn buildCommand(paths: Paths, argv: *[8][]const u8) []const []const u8 {
    argv[0..4].* = .{ paths.zig, "build", paths.game_install_step, "game-library" };
    var count: usize = 4;
    if (paths.editor_assets_step) |step| {
        argv[count] = step;
        count += 1;
    }
    argv[count..][0..2].* = .{ "--prefix", paths.install_prefix };
    return argv[0 .. count + 2];
}

/// `zig build export --prefix <folder> -Dexport-kind=<kind>`.
fn exportCommand(paths: Paths, argv: *[8][]const u8, folder: []const u8, kind: ExportKind, flag: *[32]u8) []const []const u8 {
    const kind_flag = std.fmt.bufPrint(flag, "-Dexport-kind={t}", .{kind}) catch unreachable;
    argv[0..6].* = .{ paths.zig, "build", "export", "--prefix", folder, kind_flag };
    return argv[0..6];
}

/// `zig build new-project -- <folder> --name=<name>`, run in egg-9's root.
fn newProjectCommand(paths: Paths, argv: *[8][]const u8, folder: []const u8, name: []const u8, flag: *[96]u8) ![]const []const u8 {
    const name_flag = try std.fmt.bufPrint(flag, "--name={s}", .{name});
    argv[0..6].* = .{ paths.zig, "build", "new-project", "--", folder, name_flag };
    return argv[0..6];
}

const test_paths: Paths = .{
    .name = "Game",
    .build_root = "/p",
    .install_prefix = "/p/zig-out",
    .game_install_step = "install-Game",
    .game_library = "lib/libGame.dylib",
    .editor_assets_step = "install-Editor-assets",
    .game_executable = "bin/Game",
    .engine_root = "/e",
    .zig = "/z/zig",
    .registry_path = "/p/assets/registry.json",
    .first_scene = "/p/assets/scenes/main.json",
};

fn expectArgv(expected: []const []const u8, actual: []const []const u8) !void {
    try std.testing.expectEqual(expected.len, actual.len);
    for (expected, actual) |a, b| try std.testing.expectEqualStrings(a, b);
}

test "a build is the game's install step and the editor's assets, into the editor's prefix" {
    var argv: [8][]const u8 = undefined;
    try expectArgv(&.{ "/z/zig", "build", "install-Game", "game-library", "install-Editor-assets", "--prefix", "/p/zig-out" }, buildCommand(test_paths, &argv));
    var packaged = test_paths;
    packaged.editor_assets_step = null;
    try expectArgv(&.{ "/z/zig", "build", "install-Game", "game-library", "--prefix", "/p/zig-out" }, buildCommand(packaged, &argv));
}

test "an export names its folder and its kind" {
    var argv: [8][]const u8 = undefined;
    var flag: [32]u8 = undefined;
    try expectArgv(&.{ "/z/zig", "build", "export", "--prefix", "/out", "-Dexport-kind=dist" }, exportCommand(test_paths, &argv, "/out", .dist, &flag));
}

test "a new project is made by the generator's step, its folder and name after the separator" {
    var argv: [8][]const u8 = undefined;
    var flag: [96]u8 = undefined;
    try expectArgv(&.{ "/z/zig", "build", "new-project", "--", "/games/Next", "--name=Next" }, try newProjectCommand(test_paths, &argv, "/games/Next", "Next", &flag));
}

test "a new project's editor is its install step alone, into the project's own zig-out" {
    var argv: [8][]const u8 = undefined;
    try expectArgv(&.{ "/z/zig", "build", "install-Editor", "--prefix", "/games/Next/zig-out" }, projectEditorCommand(test_paths, &argv, "/games/Next/zig-out"));
}

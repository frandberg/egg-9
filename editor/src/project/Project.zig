//! The project the editor has open, and what the editor does with it: builds its game, runs the game
//! as its own program, exports it, and makes and opens projects. Each is `zig build` in the project's
//! directory as a child process (`Process`), so the editor stays responsive and the build's lines reach
//! the Log as they come.
//!
//! **The game kept built while a project is open** (`watcher`): `zig build --watch` over what Play runs,
//! the game's library and its assets (`watchCommand`), rebuilding them as their sources change — the
//! game's, the engine's, its assets' and its build's own — which the editor then loads.
//!
//! **One build at a time beside it, and the game apart from both.** A build is refused while one runs.
//! Each builds what its action needs, into the project's own `zig-out`: opening a project never built
//! the game's library and its assets (`buildCommand`); Run the game's own program and its assets
//! (`runCommand`), then its executable started directly, never through `zig build run`, so Stop's
//! interrupt reaches the game rather than a build runner (root `CLAUDE.md`, smoke tests).
//!
//! **The project is chosen at run time** (`read`): its directory, its `project.zon` (`asset.Project`),
//! and where its build installs the game, by the build's own convention (`asset.Project.findInstalled`).
//! What is not the project's comes from the editor's build: egg-9's root, where `new-project` runs,
//! and the `zig` that built the editor, so a build from the editor is the one a terminal in the project
//! would run with that compiler.

const std = @import("std");
const builtin = @import("builtin");
const asset = @import("asset");
const options = @import("editor_options");
const Status = @import("../ui/Status.zig");
const Process = @import("Process.zig");
const tools = @import("tools.zig");

const log = std.log.scoped(.editor);

const Project = @This();

/// egg-9's root, where `zig build new-project` runs.
engine_root: [:0]const u8 = options.engine_root,
/// The `zig` that built the editor: every build of a project runs it, so the game library it builds
/// carries the editor's fingerprint.
zig: [:0]const u8 = options.zig_exe,
/// The options handing every build of a project the editor's build tools (`tools.zig`), once
/// `findTools` has found them; owned.
tool_flags: ?tools.Flags = null,
/// The project open, or `null` before one is.
open: ?Opened = null,
/// The build running now, if any.
build: Process = .{ .source = .build },
/// The open project's game rebuilt as its sources change, while one is open (`startWatching`).
watcher: Process = .{ .source = .build },
/// When the watcher ended by itself, the newest of the files configuring the project reads
/// (`readConfigureTime`): it starts again once one is newer. `null` while it runs or none is open.
watcher_ended: ?i96 = null,
/// Frames since the files configuring the project reads were last looked at, while the watcher is
/// ended.
configure_watch: u32 = 0,
/// The game, run as its own program, while it runs.
game: Process = .{ .source = .game },
/// What follows the build running now, if it succeeds.
then: Then = .nothing,

/// A project read: where everything of it is, in its own arena.
pub const Opened = struct {
    arena: std.heap.ArenaAllocator,
    paths: Paths,

    pub fn deinit(self: *Opened) void {
        self.arena.deinit();
        self.* = undefined;
    }
};

/// Where a project and what its build installs are, absolute unless said otherwise.
pub const Paths = struct {
    /// The game's name: its executable's and its library's.
    name: [:0]const u8,
    /// The project's directory: where `zig build` runs.
    build_root: [:0]const u8,
    /// Where the editor's builds of the project install: its own `zig-out`.
    install_prefix: [:0]const u8,
    /// The step installing the game alone, with its assets: what Run builds.
    game_install_step: [:0]const u8,
    /// The step installing the game's assets alone: what Build builds beside the library.
    assets_install_step: [:0]const u8,
    /// The game's executable, from the install prefix.
    game_executable: [:0]const u8,
    /// The game as a library, from the install prefix: what Play loads, and reloads when it changes.
    game_library: [:0]const u8,
    /// The game's installed assets — its manifest and the artifacts it names — which the editor serves
    /// (`Assets.openRoot`).
    assets_root: [:0]const u8,
    /// The project's registry: where its assets are named and their sources found.
    registry_path: [:0]const u8,
    /// The scene the editor opens the first time: `project.zon`'s.
    first_scene: [:0]const u8,
    /// `--fork=<egg-9's root>` for a project naming egg-9 by URL, which every build of it passes so it
    /// is built against the editor's egg-9 (`tools.findForkFlag`); `null` for one naming it by path.
    engine_fork: ?[:0]const u8 = null,
};

/// What a directory needs to be a project, as a sentence ends: "it needs …".
pub const requirement = "a build.zig and a " ++ asset.Project.file_name;

/// Whether `directory` is a project the editor can open: its own build, and a `project.zon`.
pub fn isProject(io: std.Io, directory: []const u8) bool {
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    for ([_][]const u8{ asset.Project.file_name, "build.zig" }) |name| {
        const path = std.fmt.bufPrint(&buffer, "{s}{s}{s}", .{ directory, std.fs.path.sep_str, name }) catch return false;
        std.Io.Dir.cwd().access(io, path, .{}) catch return false;
    }
    return true;
}

/// The project in `directory`: its `project.zon` read, and where its build puts the game worked out.
/// `error.ProjectUnrecognized` when it is none (`isProject`); `error.ProjectFileInvalid` when its `project.zon`
/// does not parse, the reason logged.
pub fn read(allocator: std.mem.Allocator, io: std.Io, directory: []const u8) (asset.Project.Error || error{ProjectUnrecognized})!Opened {
    var arena_state: std.heap.ArenaAllocator = .init(allocator);
    errdefer arena_state.deinit();
    const arena = arena_state.allocator();
    const cwd = std.Io.Dir.cwd();
    if (!isProject(io, directory)) return error.ProjectUnrecognized;
    const root = cwd.realPathFileAlloc(io, directory, arena) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => return error.ProjectUnrecognized,
    };
    const file = try std.fs.path.join(arena, &.{ root, asset.Project.file_name });
    const source = cwd.readFileAllocOptions(io, file, arena, .limited(1 << 20), .of(u8), 0) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => return error.ProjectUnrecognized,
    };
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const description = asset.Project.parse(allocator, arena, source, &diagnostics) catch |err| {
        if (err == error.ProjectFileInvalid) for (diagnostics.errors) |problem| log.warn("{s}: {s}", .{ file, problem.msg });
        return err;
    };
    const installed = try asset.Project.findInstalled(arena, description.name, builtin.os.tag);
    const prefix = try std.fs.path.join(arena, &.{ root, "zig-out" });
    return .{ .arena = arena_state, .paths = .{
        .name = try arena.dupeSentinel(u8, description.name, 0),
        .build_root = try arena.dupeSentinel(u8, root, 0),
        .install_prefix = try arena.dupeSentinel(u8, prefix, 0),
        .game_install_step = try arena.dupeSentinel(u8, installed.install_step, 0),
        .assets_install_step = try arena.dupeSentinel(u8, installed.assets_install_step, 0),
        .game_executable = try arena.dupeSentinel(u8, installed.executable, 0),
        .game_library = try arena.dupeSentinel(u8, installed.library, 0),
        .assets_root = try std.fs.path.joinZ(arena, &.{ prefix, installed.assets }),
        .registry_path = try std.fs.path.joinZ(arena, &.{ root, description.registry }),
        .first_scene = try std.fs.path.joinZ(arena, &.{ root, description.first_scene }),
        .engine_fork = try tools.findForkFlag(allocator, arena, io, root, options.engine_root),
    } };
}

/// Whether `paths`' game has been built and installed where the editor reads it: its library and its
/// assets' manifest.
pub fn isInstalled(allocator: std.mem.Allocator, io: std.Io, paths: Paths) bool {
    const cwd = std.Io.Dir.cwd();
    const library = std.fs.path.join(allocator, &.{ paths.install_prefix, paths.game_library }) catch return false;
    defer allocator.free(library);
    const manifest = std.fs.path.join(allocator, &.{ paths.assets_root, asset.manifest_file_name }) catch return false;
    defer allocator.free(manifest);
    cwd.access(io, library, .{}) catch return false;
    cwd.access(io, manifest, .{}) catch return false;
    return true;
}

/// What a build is for: what to do once it succeeds.
pub const Then = union(enum) {
    nothing,
    /// Start the game it built.
    run,
    /// Say where the export went: the folder, owned.
    exported: []u8,
    /// Build the project it made, in this directory, owned, then open it.
    build_made: []u8,
    /// Open the project it built: handed to the application by `poll`.
    open: Opened,
};

/// Something the application acts on, from `poll`.
pub const Event = union(enum) {
    /// A project built and ready to open, in the editor's place: the application's from here.
    open: Opened,
};

/// Find the build tools beside the editor, for every build of a project to run. When the platform
/// will not say where the editor is, that is logged and each build refuses for want of them.
pub fn findTools(self: *Project, allocator: std.mem.Allocator, io: std.Io) std.mem.Allocator.Error!void {
    self.tool_flags = tools.findFlags(allocator, io) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            log.warn("cannot find the build tools beside the editor ({t}): no project will build", .{err});
            return;
        },
    };
}

/// Stop what runs, waiting for it — a build, the watcher, the game — and forget the project.
pub fn deinit(self: *Project, allocator: std.mem.Allocator) void {
    self.build.stop();
    self.stopWatching();
    self.game.stop();
    freeThen(allocator, &self.then);
    if (self.open) |*opened| opened.deinit();
    self.open = null;
    if (self.tool_flags) |*flags| tools.freeFlags(allocator, flags);
    self.tool_flags = null;
}

/// What every build of `paths`' project passes `zig build` beside its steps: `compile_flags`, the
/// tools' options and its fork onto the editor's egg-9 if it has one, collected in `buffer`.
fn collectFlags(self: *const Project, paths: Paths, buffer: *[max_flags][]const u8) []const []const u8 {
    @memcpy(buffer[0..compile_flags.len], compile_flags);
    const flags: []const []const u8 = if (self.tool_flags) |*found| found else &.{};
    @memcpy(buffer[compile_flags.len..][0..flags.len], flags);
    var count = compile_flags.len + flags.len;
    if (paths.engine_fork) |fork| {
        buffer[count] = fork;
        count += 1;
    }
    return buffer[0..count];
}

fn freeThen(allocator: std.mem.Allocator, then: *Then) void {
    switch (then.*) {
        .exported, .build_made => |owned| allocator.free(owned),
        .open => |*opened| opened.deinit(),
        .nothing, .run => {},
    }
    then.* = .nothing;
}

pub fn isBuilding(self: *const Project) bool {
    return self.build.isRunning();
}

/// The open project's folder, or egg-9's with none open.
pub fn findFolder(self: *const Project) []const u8 {
    return if (self.open) |opened| opened.paths.build_root else self.engine_root;
}

/// The folder the open project is in — or egg-9 is, with none open: where another project likely is,
/// and where a new one goes.
pub fn findNeighborFolder(self: *const Project) []const u8 {
    const here = self.findFolder();
    return std.fs.path.dirname(here) orelse here;
}

pub fn isGameRunning(self: *const Project) bool {
    return self.game.isRunning();
}

/// Start a build in `cwd`, then do `then` (owned from here) if it succeeds.
fn startBuild(self: *Project, allocator: std.mem.Allocator, io: std.Io, status: *Status, argv: []const []const u8, cwd: []const u8, then: Then, what: []const u8) void {
    var owned = then;
    if (self.isBuilding()) {
        freeThen(allocator, &owned);
        return status.set("a build is already running", .{});
    }
    self.build.start(io, argv, cwd) catch |err| {
        freeThen(allocator, &owned);
        return status.set("cannot start {s}: {t}", .{ what, err });
    };
    self.then = owned;
    status.set("{s}…", .{what});
}

/// Start keeping the open project's game built: its library and its assets rebuilt as their sources
/// change, until `stopWatching`. A watcher that cannot start says so in the status line.
pub fn startWatching(self: *Project, io: std.Io, status: *Status) void {
    const paths = (self.open orelse return).paths;
    self.watcher_ended = null;
    var argv: [max_argv][]const u8 = undefined;
    var flags: [max_flags][]const u8 = undefined;
    self.watcher.start(io, watchCommand(self.zig, paths, self.collectFlags(paths, &flags), &argv), paths.build_root) catch |err| {
        status.set("cannot keep the game built: {t}", .{err});
    };
}

/// Stop keeping the game built, waiting for the watcher to end.
pub fn stopWatching(self: *Project) void {
    self.watcher.stop();
    self.watcher_ended = null;
}

/// Each update: a watcher that ended by itself said so in the status line, and started again once a
/// file configuring the project reads is newer than when it ended — `zig build --watch` ends when the
/// build itself cannot be compiled, and watches nothing until it is started again.
pub fn keepWatching(self: *Project, io: std.Io, status: *Status) void {
    const paths = (self.open orelse return).paths;
    if (self.watcher.collect()) |end| {
        self.watcher_ended = readConfigureTime(io, paths) orelse 0;
        self.configure_watch = 0;
        switch (end) {
            .ended => status.set("the game is no longer kept built; the Log has why, and a change to {s} starts it again", .{configure_files_named}),
            .failed => |err| status.set("the game's build could not be watched: {t}", .{err}),
        }
        return;
    }
    const ended = self.watcher_ended orelse return;
    self.configure_watch += 1;
    if (self.configure_watch < 60) return;
    self.configure_watch = 0;
    const newest = readConfigureTime(io, paths) orelse return;
    if (newest <= ended) return;
    self.startWatching(io, status);
    if (self.watcher.isRunning()) status.set("the build changed; keeping the game built again", .{});
}

/// The files configuring a project reads, its own: its build, its packages, its description and its
/// registry, by the build's convention.
const configure_files = [_][]const u8{ "build.zig", "build.zig.zon", asset.Project.file_name };
const configure_files_named = "build.zig, build.zig.zon, " ++ asset.Project.file_name ++ " or the registry";

/// The newest modification time, in nanoseconds, among the files configuring `paths`' project reads;
/// `null` when none can be read.
fn readConfigureTime(io: std.Io, paths: Paths) ?i96 {
    const cwd = std.Io.Dir.cwd();
    var newest: ?i96 = null;
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    for (configure_files ++ [_][]const u8{""}) |name| {
        const path = if (name.len == 0) paths.registry_path else std.fmt.bufPrint(&buffer, "{s}{s}{s}", .{ paths.build_root, std.fs.path.sep_str, name }) catch continue;
        const stat = cwd.statFile(io, path, .{}) catch continue;
        newest = @max(newest orelse stat.mtime.nanoseconds, stat.mtime.nanoseconds);
    }
    return newest;
}

/// Run the open project's game as its own program, built first; stop it while it runs.
pub fn runGame(self: *Project, allocator: std.mem.Allocator, io: std.Io, status: *Status) void {
    if (self.isGameRunning()) {
        self.game.interrupt();
        status.set("stopping the game", .{});
        return;
    }
    const paths = (self.open orelse return).paths;
    var argv: [max_argv][]const u8 = undefined;
    var flags: [max_flags][]const u8 = undefined;
    self.startBuild(allocator, io, status, runCommand(self.zig, paths, self.collectFlags(paths, &flags), &argv), paths.build_root, .run, "building to run");
}

/// Package the open project's game to ship into `folder`.
pub fn exportGame(self: *Project, allocator: std.mem.Allocator, io: std.Io, status: *Status, folder: []const u8) std.mem.Allocator.Error!void {
    const paths = (self.open orelse return).paths;
    var argv: [max_argv][]const u8 = undefined;
    var flags: [max_flags][]const u8 = undefined;
    const owned = try allocator.dupe(u8, folder);
    self.startBuild(allocator, io, status, exportCommand(self.zig, self.collectFlags(paths, &flags), &argv, folder), paths.build_root, .{ .exported = owned }, "exporting");
}

/// Make a project named `name` in `folder`, build it, and open it in the editor's place: three steps,
/// each waiting on the one before, so a failure at any of them is in the Log.
pub fn createProject(self: *Project, allocator: std.mem.Allocator, io: std.Io, status: *Status, folder: []const u8, name: []const u8) std.mem.Allocator.Error!void {
    var argv: [max_argv][]const u8 = undefined;
    var name_flag: [96]u8 = undefined;
    const owned = try allocator.dupe(u8, folder);
    const command = newProjectCommand(self.zig, &argv, folder, name, &name_flag) catch {
        allocator.free(owned);
        return status.set("the name is too long", .{});
    };
    self.startBuild(allocator, io, status, command, self.engine_root, .{ .build_made = owned }, "making the project");
}

/// The project `opened` (owned from here), built so the editor can open it: its game, its library and
/// its assets, into its own `zig-out`. `poll` hands it back once the build succeeds.
pub fn buildToOpen(self: *Project, allocator: std.mem.Allocator, io: std.Io, status: *Status, opened: Opened) void {
    var argv: [max_argv][]const u8 = undefined;
    var flags: [max_flags][]const u8 = undefined;
    var message: [128]u8 = undefined;
    const what = std.fmt.bufPrint(&message, "building {s} to open it", .{opened.paths.name}) catch "building the project to open it";
    self.startBuild(allocator, io, status, buildCommand(self.zig, opened.paths, self.collectFlags(opened.paths, &flags), &argv), opened.paths.build_root, .{ .open = opened }, what);
}

/// Once an update: a build or a game that ended said so, and what follows a build done.
pub fn poll(self: *Project, allocator: std.mem.Allocator, io: std.Io, status: *Status) std.mem.Allocator.Error!?Event {
    if (self.game.collect()) |end| reportGame(status, end);
    const end = self.build.collect() orelse return null;
    var then = self.then;
    self.then = .nothing;
    defer freeThen(allocator, &then);
    if (!end.succeeded()) {
        reportFailedBuild(status, end);
        return null;
    }
    switch (then) {
        .nothing => {},
        .run => {
            const paths = (self.open orelse return null).paths;
            const executable = try std.fs.path.join(allocator, &.{ paths.install_prefix, paths.game_executable });
            defer allocator.free(executable);
            self.game.start(io, &.{executable}, paths.build_root) catch |err| {
                status.set("cannot run {s}: {t}", .{ executable, err });
                return null;
            };
            status.set("running {s}", .{paths.name});
        },
        .exported => |folder| if (self.open) |opened| status.set("exported {s} to {s}", .{ opened.paths.name, folder }),
        .build_made => |folder| {
            const opened = read(allocator, io, folder) catch |err| {
                status.set("made the project, but cannot read it: {t}", .{err});
                return null;
            };
            self.buildToOpen(allocator, io, status, opened);
        },
        .open => |opened| {
            // Handed on: the application's from here.
            then = .nothing;
            return .{ .open = opened };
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

/// What every build of a project from the editor passes `zig build` beside its steps and the tools'
/// options: `-fincremental` where Zig's incremental compilation runs, x86_64 Linux. On macOS Zig
/// 0.17's compiler panics with it (`editor/CLAUDE.md`).
const compile_flags: []const []const u8 = if (builtin.os.tag == .linux and builtin.cpu.arch == .x86_64) &.{"-fincremental"} else &.{};

/// The most a build's flags (`collectFlags`) and a whole command line hold.
const max_flags = compile_flags.len + @typeInfo(tools.Flags).array.len + 1;
const max_argv = 8 + max_flags;

/// `zig build install-<name>-assets game-library --prefix <prefix>`: the game as the library Play
/// loads, and its assets, into the project's own `zig-out` — once, for a project never built.
fn buildCommand(zig: []const u8, paths: Paths, flags: []const []const u8, argv: *[max_argv][]const u8) []const []const u8 {
    argv[0..6].* = .{ zig, "build", paths.assets_install_step, "game-library", "--prefix", paths.install_prefix };
    @memcpy(argv[6..][0..flags.len], flags);
    return argv[0 .. 6 + flags.len];
}

/// The same as `buildCommand`, kept built: `--watch`, so it rebuilds as its inputs change until it is
/// interrupted.
fn watchCommand(zig: []const u8, paths: Paths, flags: []const []const u8, argv: *[max_argv][]const u8) []const []const u8 {
    argv[0..7].* = .{ zig, "build", paths.assets_install_step, "game-library", "--prefix", paths.install_prefix, "--watch" };
    @memcpy(argv[7..][0..flags.len], flags);
    return argv[0 .. 7 + flags.len];
}

/// `zig build install-<name> --prefix <prefix>`: the game as its own program, and its assets, into the
/// project's own `zig-out`.
fn runCommand(zig: []const u8, paths: Paths, flags: []const []const u8, argv: *[max_argv][]const u8) []const []const u8 {
    argv[0..5].* = .{ zig, "build", paths.game_install_step, "--prefix", paths.install_prefix };
    @memcpy(argv[5..][0..flags.len], flags);
    return argv[0 .. 5 + flags.len];
}

/// `zig build export --prefix <folder>`, its flags after: packaged as the project's build packages an
/// export by default, on the GPU backend its build defaults to.
fn exportCommand(zig: []const u8, flags: []const []const u8, argv: *[max_argv][]const u8, folder: []const u8) []const []const u8 {
    argv[0..5].* = .{ zig, "build", "export", "--prefix", folder };
    @memcpy(argv[5..][0..flags.len], flags);
    return argv[0 .. 5 + flags.len];
}

/// `zig build new-project -- <folder> --name=<name>`, run in egg-9's root.
fn newProjectCommand(zig: []const u8, argv: *[max_argv][]const u8, folder: []const u8, name: []const u8, flag: *[96]u8) ![]const []const u8 {
    const name_flag = try std.fmt.bufPrint(flag, "--name={s}", .{name});
    argv[0..6].* = .{ zig, "build", "new-project", "--", folder, name_flag };
    return argv[0..6];
}

const test_paths: Paths = .{
    .name = "Game",
    .build_root = "/p",
    .install_prefix = "/p/zig-out",
    .game_install_step = "install-Game",
    .assets_install_step = "install-Game-assets",
    .game_library = "lib/libGame.dylib",
    .game_executable = "bin/Game",
    .assets_root = "/p/zig-out/Resources/Game/Assets",
    .registry_path = "/p/assets/registry.json",
    .first_scene = "/p/assets/scenes/main.json",
};

fn expectArgv(expected: []const []const u8, actual: []const []const u8) !void {
    try std.testing.expectEqual(expected.len, actual.len);
    for (expected, actual) |a, b| try std.testing.expectEqualStrings(a, b);
}

test "a build is the game's library and its assets, into the project's own zig-out, its flags after" {
    var argv: [max_argv][]const u8 = undefined;
    try expectArgv(&.{ "/z/zig", "build", "install-Game-assets", "game-library", "--prefix", "/p/zig-out" }, buildCommand("/z/zig", test_paths, &.{}, &argv));
    try expectArgv(&.{ "/z/zig", "build", "install-Game-assets", "game-library", "--prefix", "/p/zig-out", "-fincremental" }, buildCommand("/z/zig", test_paths, &.{"-fincremental"}, &argv));
}

test "the game is kept built by the same steps, watched, its flags after" {
    var argv: [max_argv][]const u8 = undefined;
    try expectArgv(&.{ "/z/zig", "build", "install-Game-assets", "game-library", "--prefix", "/p/zig-out", "--watch" }, watchCommand("/z/zig", test_paths, &.{}, &argv));
    try expectArgv(&.{ "/z/zig", "build", "install-Game-assets", "game-library", "--prefix", "/p/zig-out", "--watch", "-fincremental" }, watchCommand("/z/zig", test_paths, &.{"-fincremental"}, &argv));
}

test "a build to run is the game's install step alone, into the project's own zig-out, its flags after" {
    var argv: [max_argv][]const u8 = undefined;
    try expectArgv(&.{ "/z/zig", "build", "install-Game", "--prefix", "/p/zig-out" }, runCommand("/z/zig", test_paths, &.{}, &argv));
    try expectArgv(&.{ "/z/zig", "build", "install-Game", "--prefix", "/p/zig-out", "-fincremental" }, runCommand("/z/zig", test_paths, &.{"-fincremental"}, &argv));
}

test "an export names its folder, its flags after" {
    var argv: [max_argv][]const u8 = undefined;
    try expectArgv(&.{ "/z/zig", "build", "export", "--prefix", "/out" }, exportCommand("/z/zig", &.{}, &argv, "/out"));
    try expectArgv(&.{ "/z/zig", "build", "export", "--prefix", "/out", "-Dmr_glsl=/e/mr_glsl" }, exportCommand("/z/zig", &.{"-Dmr_glsl=/e/mr_glsl"}, &argv, "/out"));
}

test "every build of a project passes the tools' options after the compile flags, and its fork last" {
    var project: Project = .{};
    var buffer: [max_flags][]const u8 = undefined;
    try std.testing.expectEqual(compile_flags.len, project.collectFlags(test_paths, &buffer).len);
    project.tool_flags = try tools.findFlags(std.testing.allocator, std.testing.io);
    defer tools.freeFlags(std.testing.allocator, &project.tool_flags.?);
    const flags = project.collectFlags(test_paths, &buffer);
    try std.testing.expectEqual(max_flags - 1, flags.len);
    for (compile_flags, flags[0..compile_flags.len]) |expected, actual| try std.testing.expectEqualStrings(expected, actual);
    for (project.tool_flags.?, flags[compile_flags.len..]) |expected, actual| try std.testing.expectEqualStrings(expected, actual);
    var forked = test_paths;
    forked.engine_fork = "--fork=/e/egg-9";
    const with_fork = project.collectFlags(forked, &buffer);
    try std.testing.expectEqual(max_flags, with_fork.len);
    try std.testing.expectEqualStrings("--fork=/e/egg-9", with_fork[max_flags - 1]);
}

test "a new project is made by the generator's step, its folder and name after the separator" {
    var argv: [max_argv][]const u8 = undefined;
    var flag: [96]u8 = undefined;
    try expectArgv(&.{ "/z/zig", "build", "new-project", "--", "/games/Next", "--name=Next" }, try newProjectCommand("/z/zig", &argv, "/games/Next", "Next", &flag));
}

test "a project is a directory with its build and a project.zon: its name, and where its build puts the game, absolute" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "project.zon", .data =
        \\.{ .name = "Game", .bundle_identifier = "dev.example.game", .first_scene = "assets/scenes/level.json" }
    });
    const directory = try tmp.dir.realPathFileAlloc(std.testing.io, ".", std.testing.allocator);
    defer std.testing.allocator.free(directory);
    // A `project.zon` alone is not a project: the editor builds it.
    try std.testing.expectError(error.ProjectUnrecognized, read(std.testing.allocator, std.testing.io, directory));
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "build.zig", .data = "" });
    var opened = try read(std.testing.allocator, std.testing.io, directory);
    defer opened.deinit();
    const paths = opened.paths;
    try std.testing.expectEqualStrings("Game", paths.name);
    try std.testing.expect(std.fs.path.isAbsolute(paths.build_root));
    // Below the project as the platform joins a directory to what `project.zon` and the build's
    // convention spell with `/`.
    const sep = std.fs.path.sep_str;
    for ([_][]const u8{ paths.first_scene, paths.registry_path, paths.assets_root }) |path| try std.testing.expect(std.mem.startsWith(u8, path, paths.build_root));
    try std.testing.expectEqualStrings(sep ++ "assets/scenes/level.json", paths.first_scene[paths.build_root.len..]);
    try std.testing.expectEqualStrings(sep ++ "assets/registry.json", paths.registry_path[paths.build_root.len..]);
    try std.testing.expectEqualStrings(sep ++ "zig-out" ++ sep ++ "Resources/Game/Assets", paths.assets_root[paths.build_root.len..]);
    try std.testing.expectEqualStrings("install-Game", paths.game_install_step);
    try std.testing.expectEqualStrings("install-Game-assets", paths.assets_install_step);
    // No `build.zig.zon` names egg-9 by URL: built as it is.
    try std.testing.expectEqual(null, paths.engine_fork);
    // One that does is built against the editor's egg-9.
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "build.zig.zon", .data = ".{ .name = .game, .dependencies = .{ .egg_9 = .{ .url = \"https://e/egg-9.tar.gz\", .hash = \"egg_9-0.1.0-abc\" } }, .paths = .{\"\"} }" });
    var by_url = try read(std.testing.allocator, std.testing.io, directory);
    defer by_url.deinit();
    try std.testing.expect(std.mem.startsWith(u8, by_url.paths.engine_fork.?, "--fork="));
    try std.testing.expectError(error.ProjectUnrecognized, read(std.testing.allocator, std.testing.io, "/nowhere/at/all"));
}

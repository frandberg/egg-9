//! A project's description, its `project.zon`: the game's name and bundle identifier, and where its
//! registry, first scene, game and program are, relative to the project's directory. The build reads
//! it as `@import("project.zon")` (`egg9.project.add`), the editor with `parse` — one type for both.

const std = @import("std");

const Project = @This();

/// The game's name: its executable, its library, its macOS bundle.
name: []const u8,
/// Reverse-DNS, unique to the game: the macOS bundle's.
bundle_identifier: []const u8,
/// The registry, whose directory every asset path is relative to.
registry: []const u8 = "assets/registry.json",
/// The scene the editor opens the first time.
first_scene: []const u8 = "assets/scenes/main.json",
/// The game's module: exports `Game`, an app.
game: []const u8 = "src/game/root.zig",
/// The program: the game on its platform, `app_desc` for the runtime.
program: []const u8 = "src/root.zig",

/// What a project's directory is recognised by.
pub const file_name = "project.zon";

pub const Error = error{
    OutOfMemory,
    /// Not ZON, or not a project's: `diagnostics` says where.
    InvalidProjectFile,
};

/// `source`, a `project.zon`, parsed: its strings in `arena`, and what is wrong with it, if anything,
/// in `diagnostics` (`errors`, each a message and a place), in `arena` too.
pub fn parse(gpa: std.mem.Allocator, arena: std.mem.Allocator, source: [:0]const u8, diagnostics: *std.zon.parse.Diagnostics) Error!Project {
    return std.zon.parse.fromSlice(Project, .{ .gpa = gpa, .arena = arena, .source = source, .diagnostics = diagnostics }) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.ParseZon => error.InvalidProjectFile,
    };
}

/// Where `egg9.project.add` installs a project's game, relative to the prefix it installs into — what a
/// tool running the project's build looks for after it.
pub const Installed = struct {
    /// The step installing the game alone: its executable and its assets.
    install_step: []const u8,
    /// The step installing the game's assets alone: for a default install, its manifest.
    assets_install_step: []const u8,
    /// The game's executable.
    executable: []const u8,
    /// The game as a dynamic library (`game-library`).
    library: []const u8,
    /// The directory holding the game's `manifest.json` and its artifacts, for a default install.
    assets: []const u8,
};

/// Where the game named `name` is installed for `os`, the paths in `arena`.
pub fn findInstalled(arena: std.mem.Allocator, name: []const u8, os: std.Target.Os.Tag) error{OutOfMemory}!Installed {
    return switch (os) {
        // A DLL goes beside the executable; there is no `lib/` on Windows.
        .windows => .{
            .install_step = try std.fmt.allocPrint(arena, "install-{s}", .{name}),
            .assets_install_step = try std.fmt.allocPrint(arena, "install-{s}-assets", .{name}),
            .executable = try std.fmt.allocPrint(arena, "bin/{s}.exe", .{name}),
            .library = try std.fmt.allocPrint(arena, "bin/{s}.dll", .{name}),
            .assets = try assetsOf(arena, name),
        },
        .macos, .ios => .{
            .install_step = try std.fmt.allocPrint(arena, "install-{s}", .{name}),
            .assets_install_step = try std.fmt.allocPrint(arena, "install-{s}-assets", .{name}),
            .executable = try std.fmt.allocPrint(arena, "bin/{s}", .{name}),
            .library = try std.fmt.allocPrint(arena, "lib/lib{s}.dylib", .{name}),
            .assets = try assetsOf(arena, name),
        },
        else => .{
            .install_step = try std.fmt.allocPrint(arena, "install-{s}", .{name}),
            .assets_install_step = try std.fmt.allocPrint(arena, "install-{s}-assets", .{name}),
            .executable = try std.fmt.allocPrint(arena, "bin/{s}", .{name}),
            .library = try std.fmt.allocPrint(arena, "lib/lib{s}.so", .{name}),
            .assets = try assetsOf(arena, name),
        },
    };
}

/// A default install's assets, per app so two apps in one prefix keep their own manifest
/// (`build/app/install.zig`).
fn assetsOf(arena: std.mem.Allocator, name: []const u8) error{OutOfMemory}![]const u8 {
    return std.fmt.allocPrint(arena, "Resources/{s}/Assets", .{name});
}

test "a project file is parsed, its paths defaulted where it leaves them out" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const project = try parse(std.testing.allocator, arena_state.allocator(),
        \\.{
        \\    .name = "Platformer",
        \\    .bundle_identifier = "dev.example.platformer",
        \\    .first_scene = "assets/scenes/level.json",
        \\}
    , &diagnostics);
    try std.testing.expectEqualStrings("Platformer", project.name);
    try std.testing.expectEqualStrings("assets/scenes/level.json", project.first_scene);
    try std.testing.expectEqualStrings("assets/registry.json", project.registry);
}

test "a file that is not a project's is refused, and says where" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    try std.testing.expectError(error.InvalidProjectFile, parse(std.testing.allocator, arena_state.allocator(), ".{ .bundle_identifier = \"x\" }", &diagnostics));
    try std.testing.expect(diagnostics.errors.len > 0);
    try std.testing.expect(std.mem.indexOf(u8, diagnostics.errors[0].msg, "name") != null);
}

test "a game is installed where the build puts it on each platform" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const mac = try findInstalled(arena, "Game", .macos);
    try std.testing.expectEqualStrings("install-Game", mac.install_step);
    try std.testing.expectEqualStrings("install-Game-assets", mac.assets_install_step);
    try std.testing.expectEqualStrings("bin/Game", mac.executable);
    try std.testing.expectEqualStrings("lib/libGame.dylib", mac.library);
    try std.testing.expectEqualStrings("Resources/Game/Assets", mac.assets);
    const windows = try findInstalled(arena, "Game", .windows);
    try std.testing.expectEqualStrings("bin/Game.exe", windows.executable);
    try std.testing.expectEqualStrings("bin/Game.dll", windows.library);
    try std.testing.expectEqualStrings("lib/libGame.so", (try findInstalled(arena, "Game", .linux)).library);
}

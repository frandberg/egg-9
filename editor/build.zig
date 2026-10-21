//! The scene editor's build.
//!
//! Like `sandbox/build.zig`, built by the engine's own `build.zig` and only through its public build
//! API — `App` and `assets` — plus `Modules` passed in where a consumer would call `b.dependency`.
//!
//! **An editor is built per game.** It edits a game's authored components and plays its scenes with
//! the game's own logic, both of which are Zig code, so the game hands its module in at build time
//! (`Project.game_module`) — the editor imports it as `game`. A schema-driven editor that could open
//! any game's scenes without rebuilding is what scene schema export, a listed next step, would allow
//! (playing them would still need the game). The game's registry is the editor's too, so the editor
//! loads and draws the same atlases the game does.

const std = @import("std");

const egg9 = @import("../build.zig");
const App = egg9.App;
const modules = @import("../build/internal/modules.zig");

/// The game the editor is built for.
pub const Project = struct {
    /// The game's name. The editor built for it is "<name> Editor" — its bundle, its window and its
    /// settings directory — so two games' editors keep their layouts and identities apart.
    name: []const u8,
    /// The game's bundle identifier; the editor's is it with `.editor` after.
    bundle_identifier: []const u8,
    /// Exports `Game` — the game, an app, which names its `Components`. See `editor/CLAUDE.md` for the
    /// contract.
    game_module: *std.Build.Module,
    registry_path: []const u8,
    /// The scene source file opened at startup, relative to the build root. The editor saves back to
    /// it, so it is the committed source, not the built artifact.
    scene_path: []const u8,
};

/// Adds the editor app and its steps, and returns the step that runs its unit tests, for the root
/// `test` step to depend on.
pub fn add(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    engine_modules: modules.Modules,
    project: Project,
) *std.Build.Step {
    const installation_kind = b.option(App.InstallationKind, "EDInstallKind", "How to install the Editor app") orelse .default;
    const scene_path = b.option([]const u8, "EditorScene", "Scene source file the editor opens") orelse project.scene_path;

    // What the editor built for this game is called. It was "Editor", with one settings directory and
    // one bundle identifier for every game's editor.
    const editor_name = b.fmt("{s} Editor", .{project.name});

    // Absolute, because the editor is run from wherever `zig-out` is and must still find the source.
    const editor_options = b.addOptions();
    editor_options.addOption([:0]const u8, "editor_name", b.allocator.dupeSentinel(u8, editor_name, 0) catch @panic("OOM"));
    editor_options.addOption([:0]const u8, "scene_path", absolutePath(b, scene_path));
    // The registry's *source*, for asset names: the manifest a build installs knows uuids and files only.
    editor_options.addOption([:0]const u8, "registry_path", absolutePath(b, project.registry_path));

    const imports = [_]std.Build.Module.Import{
        .{ .name = "egg-9", .module = engine_modules.engine },
        .{ .name = "application", .module = engine_modules.application },
        .{ .name = "imgui_integration", .module = engine_modules.imgui },
        .{ .name = "game", .module = project.game_module },
        // The authoring formats — the registry the registry index reads — which the engine facade does
        // not re-export: a game has no use for them.
        .{ .name = "asset", .module = engine_modules.asset },
        // `isBoundedString` and its kin, for carrying an edit across a selection leaf by leaf.
        .{ .name = "utils", .module = engine_modules.utils },
        // The registry's one write path, for registering what the editor makes: a scene, a prefab.
        .{ .name = "registry_ops", .module = engine_modules.registry },
    };
    const editor_module = b.createModule(.{
        .root_source_file = b.path("editor/src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &imports,
    });
    editor_module.addOptions("editor_options", editor_options);
    // The UI font and the icons merged into it (`ui/icons.zig`), embedded. Anonymous imports because
    // `@embedFile` cannot reach outside a module's own directory, and each font sits beside its licence
    // in `editor/fonts/`, not among the sources.
    editor_module.addAnonymousImport("inter_ttf", .{ .root_source_file = b.path("editor/fonts/Inter-Regular.ttf") });
    editor_module.addAnonymousImport("lucide_ttf", .{ .root_source_file = b.path("editor/fonts/Lucide.ttf") });

    // The editor's own logic that needs no window or device — viewport mappings, input routing,
    // selection, history. Its own root: `root.zig` is a whole app, which a test binary cannot be.
    const tests_module = b.createModule(.{
        .root_source_file = b.path("editor/src/tests.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &imports,
    });
    tests_module.addOptions("editor_options", editor_options);
    const tests = b.addRunArtifact(b.addTest(.{ .root_module = tests_module }));

    const app = App.create(b, .{
        .name = "Editor",
        .engine_builder = b,
        .installation_kind = installation_kind,
        .app_module = editor_module,
        .assets = .{
            .tools = .{
                .shader_compiler = engine_modules.shader_compiler,
                .asset_registry = engine_modules.asset_registry,
                .asset_baker = engine_modules.asset_baker,
            },
            .registry_path = project.registry_path,
        },
        .gfx_backend = .vulkan,
        .macos_info_plist = .{ .generated = .{
            .bundle_identifier = b.fmt("{s}.editor", .{project.bundle_identifier}),
            .bundle_name = editor_name,
        } },
    });

    const install_step = app.install();
    b.getInstallStep().dependOn(install_step);

    const run_step = b.step("editor", "Run the scene editor");
    const run_cmd = b.addRunArtifact(app.exe);
    run_cmd.step.dependOn(install_step);
    run_step.dependOn(&run_cmd.step);
    run_cmd.addPassthruArgs();

    return &tests.step;
}

/// `path` as an absolute path: itself when it already is one, from the build root when it is not. It
/// was always joined onto the root, so `-DEditorScene=/some/scene.json` became a path under the
/// repository that could not exist, and the editor failed to start.
fn absolutePath(b: *std.Build, path: []const u8) [:0]const u8 {
    if (std.fs.path.isAbsolute(path)) return b.allocator.dupeSentinel(u8, path, 0) catch @panic("OOM");
    return b.root.joinStringZ(b.allocator, path) catch @panic("OOM");
}

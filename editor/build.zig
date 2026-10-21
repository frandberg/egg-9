//! The scene editor's build: an editor for one project's game, made by `egg9.project.add`
//! (`build/project/project.zig`); and its unit tests, which egg-9's own build runs (`addTests`).
//!
//! **Through the engine's builder.** The editor's sources, its fonts and the engine's modules are
//! reached through `engine_builder` — the builder that ran egg-9's `build()` — never through the
//! caller's `b`, whose paths are the project's. So the same call builds an editor here and in a project
//! that depends on egg-9. It took this repository's internal `Modules` once, which no project has.
//!
//! **An editor is built per project, and plays its game as a library.** It edits a game's authored
//! components — the engine's — and plays its scenes with the game's own logic, which it loads from the
//! project's `game-library` (`Project.game_library`, installed beside it) rather than compiling it in,
//! so a rebuilt game is reloaded with the editor still open (`editor/CLAUDE.md`). The game's registry
//! is the editor's too, so the editor loads and draws the same atlases the game does.

const std = @import("std");

const App = @import("../build/app/App.zig");
const asset_pipeline = @import("../build/assets/assets.zig");

/// The game the editor is built for.
pub const Project = struct {
    /// The game's name. The editor built for it is "<name> Editor" — its bundle, its window and its
    /// settings directory — so two games' editors keep their layouts and identities apart.
    name: []const u8,
    /// The game's bundle identifier; the editor's is it with `.editor` after.
    bundle_identifier: []const u8,
    /// The game as a dynamic library (`game-library`), which the editor loads to play, and reloads when
    /// it is built again. Installed with the editor.
    game_library: *std.Build.Step.Compile,
    /// From the build root, as every path here is.
    registry_path: []const u8,
    /// The scene source file opened the first time. The editor saves back to it, so it is the
    /// committed source, not the built artifact.
    scene_path: []const u8,
    /// The step installing the game alone (`install-<name>`), which the editor's Build and Run run.
    game_install_step: []const u8,
    /// The game's executable as installed by that step, from the install prefix (`bin/<name>`).
    game_executable: []const u8,
    tools: asset_pipeline.Tools,
};

/// Adds the editor app and its steps: `editor` runs it, `-Deditor-kind` says how it is installed.
pub fn add(b: *std.Build, engine_builder: *std.Build, project: Project) void {
    const installation_kind = b.option(App.InstallationKind, "editor-kind", "How to install the editor: default, portable or dist") orelse .default;
    const engine = engine_builder.modules.get("egg-9") orelse @panic("egg-9's modules are missing; was its build() run?");
    const target = engine.resolved_target.?;
    const optimize = engine.optimize.?;

    // What the editor built for this game is called. It was "Editor", with one settings directory and
    // one bundle identifier for every game's editor.
    const editor_name = b.fmt("{s} Editor", .{project.name});

    // Absolute, because the editor is run from wherever `zig-out` is and must still find the sources.
    const editor_options = b.addOptions();
    editor_options.addOption([:0]const u8, "editor_name", b.allocator.dupeSentinel(u8, editor_name, 0) catch @panic("OOM"));
    editor_options.addOption([:0]const u8, "project_name", b.allocator.dupeSentinel(u8, project.name, 0) catch @panic("OOM"));
    // What the editor's Project menu runs (`project/Project.zig`): `zig build` in this build's root,
    // with the `zig` that built it — the build a terminal there would run. egg-9's root for its
    // generator. Not the install prefix, which a build script cannot know in Zig 0.17 (`--prefix` is
    // the make phase's): the editor's builds install into the root's own `zig-out`.
    // A default install finds its prefix from its own executable, and reinstalls its own assets with
    // every build; a packaged one has them inside it.
    editor_options.addOption(bool, "installed_by_default", installation_kind == .default);
    editor_options.addOption([:0]const u8, "build_root", b.root.joinStringZ(b.allocator, "") catch @panic("OOM"));
    editor_options.addOption([:0]const u8, "game_install_step", b.allocator.dupeSentinel(u8, project.game_install_step, 0) catch @panic("OOM"));
    editor_options.addOption([:0]const u8, "game_executable", b.allocator.dupeSentinel(u8, project.game_executable, 0) catch @panic("OOM"));
    // Where the game's library is installed, from the prefix: `lib/` for a shared object, `bin/` for a DLL.
    const library_directory = if (target.result.os.tag == .windows) "bin" else "lib";
    const library_path = b.fmt("{s}/{s}", .{ library_directory, project.game_library.out_filename });
    editor_options.addOption([:0]const u8, "game_library", b.allocator.dupeSentinel(u8, library_path, 0) catch @panic("OOM"));
    editor_options.addOption([:0]const u8, "engine_root", engine_builder.root.joinStringZ(b.allocator, "") catch @panic("OOM"));
    editor_options.addOption([:0]const u8, "zig_exe", b.allocator.dupeSentinel(u8, b.graph.zig_exe, 0) catch @panic("OOM"));
    editor_options.addOption([:0]const u8, "scene_path", absolutePath(b, project.scene_path));
    // The registry's *source*, for asset names: the manifest a build installs knows uuids and files only.
    editor_options.addOption([:0]const u8, "registry_path", absolutePath(b, project.registry_path));

    const imports = editorImports(engine_builder);
    const editor_module = engine_builder.createModule(.{
        .root_source_file = engine_builder.path("editor/src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &imports,
    });
    editor_module.addOptions("editor_options", editor_options);
    // The UI font and the icons merged into it (`ui/icons.zig`), embedded. Anonymous imports because
    // `@embedFile` cannot reach outside a module's own directory, and each font sits beside its licence
    // in `editor/fonts/`, not among the sources.
    editor_module.addAnonymousImport("inter_ttf", .{ .root_source_file = engine_builder.path("editor/fonts/Inter-Regular.ttf") });
    editor_module.addAnonymousImport("lucide_ttf", .{ .root_source_file = engine_builder.path("editor/fonts/Lucide.ttf") });

    const app = App.create(b, .{
        .name = "Editor",
        .engine_builder = engine_builder,
        .installation_kind = installation_kind,
        .app_module = editor_module,
        .assets = .{ .tools = project.tools, .registry_path = project.registry_path },
        .gfx_backend = .vulkan,
        .macos_info_plist = .{ .generated = .{
            .bundle_identifier = b.fmt("{s}.editor", .{project.bundle_identifier}),
            .bundle_name = editor_name,
        } },
    });

    const install_step = app.install();
    // The game it plays, beside it: the editor is no use without it.
    install_step.dependOn(&b.addInstallArtifact(project.game_library, .{}).step);
    b.getInstallStep().dependOn(install_step);

    const run_step = b.step("editor", "Run the scene editor");
    const run_cmd = b.addRunArtifact(app.exe);
    run_cmd.step.dependOn(install_step);
    run_step.dependOn(&run_cmd.step);
    run_cmd.addPassthruArgs();
}

/// The editor's unit tests, as a step: its logic that needs no window or device — viewport mappings,
/// input routing, selection, history. A root of their own, since `root.zig` is a whole app, which a
/// test binary cannot be. The options are what the editor is built with for a project; the tests
/// need them to compile and read none, so they are fixed here and no project is involved.
pub fn addTests(b: *std.Build) *std.Build.Step {
    const engine = engineModule(b, "egg-9");
    const options = b.addOptions();
    inline for (.{ "editor_name", "project_name", "build_root", "game_install_step", "game_executable", "game_library", "engine_root", "zig_exe", "scene_path", "registry_path" }) |name| {
        options.addOption([:0]const u8, name, "test-" ++ name);
    }
    options.addOption(bool, "installed_by_default", true);
    const imports = editorImports(b);
    const tests_module = b.createModule(.{
        .root_source_file = b.path("editor/src/tests.zig"),
        .target = engine.resolved_target.?,
        .optimize = engine.optimize.?,
        .imports = &imports,
    });
    tests_module.addOptions("editor_options", options);
    return &b.addRunArtifact(b.addTest(.{ .root_module = tests_module })).step;
}

/// The engine's modules the editor imports, by the names it imports them as.
fn editorImports(engine_builder: *std.Build) [6]std.Build.Module.Import {
    return .{
        .{ .name = "egg-9", .module = engineModule(engine_builder, "egg-9") },
        .{ .name = "application", .module = engineModule(engine_builder, "application") },
        .{ .name = "imgui_integration", .module = engineModule(engine_builder, "imgui_integration") },
        // The authoring formats — the registry the registry index reads — which the engine facade does
        // not re-export: a game has no use for them.
        .{ .name = "asset", .module = engineModule(engine_builder, "asset") },
        // `isBoundedString` and its kin, for carrying an edit across a selection leaf by leaf.
        .{ .name = "utils", .module = engineModule(engine_builder, "utils") },
        // The registry's one write path, for registering what the editor makes: a scene, a prefab.
        .{ .name = "registry_ops", .module = engineModule(engine_builder, "registry_ops") },
    };
}

fn engineModule(engine_builder: *std.Build, name: []const u8) *std.Build.Module {
    return engine_builder.modules.get(name) orelse std.debug.panic("egg-9 has no module '{s}'", .{name});
}

/// `path` as an absolute path: itself when it already is one, from the build root when it is not. It
/// was always joined onto the root once, so an absolute scene path became a path under the
/// repository that could not exist, and the editor failed to start.
fn absolutePath(b: *std.Build, path: []const u8) [:0]const u8 {
    if (std.fs.path.isAbsolute(path)) return b.allocator.dupeSentinel(u8, path, 0) catch @panic("OOM");
    return b.root.joinStringZ(b.allocator, path) catch @panic("OOM");
}

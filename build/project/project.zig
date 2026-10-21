//! A project: a game made with egg-9, as one directory — `build.zig`, `build.zig.zon`, `project.zon`,
//! `src/` and `assets/` — and everything built from it. `add` is the whole of a project's build:
//!
//! ```zig
//! const egg9 = @import("egg_9");
//! pub fn build(b: *std.Build) void {
//!     const target = b.standardTargetOptions(.{});
//!     const optimize = b.standardOptimizeOption(.{});
//!     const engine = b.dependency("egg_9", .{ .target = target, .optimize = optimize });
//!     _ = egg9.project.add(b, .{ .engine = .fromDependency(engine), .description = @import("project.zon") });
//! }
//! ```
//!
//! It makes, from the description alone:
//! - the game (`game`, its `asset_names`), the program around it, and the app — `zig build run`,
//!   `zig build install`, `-Dkind` choosing how it is installed;
//! - the export — `zig build export`, the app packaged to ship (`-Dexport-kind`, `dist` on macOS,
//!   where MoltenVK is bundled, `portable` elsewhere) under `--prefix`, the game compiled in;
//! - the project's editor — `zig build editor` (`editor/build.zig`);
//! - `zig build asset-reg -- …`, the registry tool on the project's registry;
//! - `zig build game-library` — the game as a dynamic library, for an editor to load and reload as its
//!   code changes (`application.library`); never what `run`, `install` or `export` ship.
//!
//! **Through the engine's builder, never the caller's paths into egg-9.** Everything of the engine's
//! — its modules, the editor's sources and fonts — is reached through `Engine.builder`, so this is the
//! same call in this repository (the sandbox, with the builder at hand) and downstream (a dependency's
//! builder). The project's own files are the caller's: `b.path` under `root`.

const std = @import("std");
const App = @import("../app/App.zig");
const asset_pipeline = @import("../assets/assets.zig");
const editor_build = @import("../../editor/build.zig");

/// What a project is: its `project.zon`. Paths are relative to the project's root.
pub const Description = struct {
    /// The game's name: its executable, its macOS bundle, and its editor's ("<name> Editor").
    name: []const u8,
    /// Reverse-DNS, unique to the game: the macOS bundle's, and its editor's with `.editor` after.
    bundle_identifier: []const u8,
    /// The registry, whose directory every asset path is relative to.
    registry: []const u8 = "assets/registry.json",
    /// The scene the editor opens the first time.
    first_scene: []const u8 = "assets/scenes/main.json",
    /// The game's module: exports `Game`, an app (`src/application/CLAUDE.md`).
    game: []const u8 = "src/game/root.zig",
    /// The program: the game on its platform, `app_desc` for the runtime.
    program: []const u8 = "src/root.zig",
};

/// The engine a project is built on: whose builder holds its modules, and its build tools.
pub const Engine = struct {
    /// The builder that ran egg-9's `build()` — `dep.builder` downstream, the root's in this
    /// repository.
    builder: *std.Build,
    tools: asset_pipeline.Tools,

    pub fn fromDependency(dep: *std.Build.Dependency) Engine {
        return .{ .builder = dep.builder, .tools = .get(dep) };
    }

    /// One of the engine's public modules, by the name a consumer would `dep.module` it by.
    fn module(self: Engine, name: []const u8) *std.Build.Module {
        return self.builder.modules.get(name) orelse std.debug.panic("egg-9 has no module '{s}'; was its build() run?", .{name});
    }
};

pub const Options = struct {
    engine: Engine,
    description: Description,
    /// The project's directory, relative to the build root: empty for a project's own `build.zig`,
    /// `sandbox` for the sandbox built from this repository's.
    root: []const u8 = "",
    /// The step that runs the game.
    run_step: []const u8 = "run",
};

/// What `add` made, for a build that wants more of it.
pub const Added = struct {
    /// `Game`, the app, as a module: what the editor plays.
    game: *std.Build.Module,
    app: App,
    /// The game as a dynamic library (`game-library`).
    library: *std.Build.Step.Compile,
    /// The project's editor's own unit tests, for a build that runs them (this repository's `test`).
    editor_tests: *std.Build.Step,
};

pub fn add(b: *std.Build, options: Options) Added {
    const engine = options.engine;
    const description = options.description;
    const tools = engine.tools;
    // The engine's target and mode: what its modules were built for, which a consumer chose when it
    // asked for the dependency.
    const engine_module = engine.module("egg-9");
    const target = engine_module.resolved_target.?;
    const optimize = engine_module.optimize.?;
    const registry = projectPath(b, options.root, description.registry);

    // Every asset, sprite and tagged entity named, so a rename breaks the build. One module, imported
    // by the game: two anonymous imports of one generated file are two modules (`build/CLAUDE.md`).
    const asset_names = b.createModule(.{
        .root_source_file = asset_pipeline.assetNames(b, tools.asset_registry, registry),
        .imports = &.{.{ .name = "asset", .module = engine.module("asset") }},
    });
    const game = b.createModule(.{
        .root_source_file = b.path(projectPath(b, options.root, description.game)),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "egg-9", .module = engine_module },
            .{ .name = "application", .module = engine.module("application") },
            .{ .name = "asset_names", .module = asset_names },
        },
    });
    const program = b.createModule(.{
        .root_source_file = b.path(projectPath(b, options.root, description.program)),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "application", .module = engine.module("application") },
            .{ .name = "game", .module = game },
        },
    });

    const bundle: App.MacOSBundleConfig = .{ .bundle_identifier = description.bundle_identifier, .bundle_name = description.name };
    const asset_info: App.AssetInfo = .{ .tools = tools, .registry_path = registry };

    const kind = b.option(App.InstallationKind, "kind", "How to install the game: default, portable or dist") orelse .default;
    const app = App.create(b, .{
        .name = description.name,
        .engine_builder = engine.builder,
        .installation_kind = kind,
        .app_module = program,
        .assets = asset_info,
        .gfx_backend = .vulkan,
        .macos_info_plist = .{ .generated = bundle },
    });
    const install_step = app.install();
    b.getInstallStep().dependOn(install_step);
    const run = b.addRunArtifact(app.exe);
    run.step.dependOn(install_step);
    run.addPassthruArgs();
    b.step(options.run_step, b.fmt("Run {s}", .{description.name})).dependOn(&run.step);

    // The export: the same program, packaged to ship. Its own executable, since the kind is compiled
    // in (`install_options`); built only when `export` is asked for.
    const default_export: App.InstallationKind = if (target.result.os.tag == .macos) .dist else .portable;
    const export_kind = b.option(App.InstallationKind, "export-kind", "How `export` packages the game: portable or dist") orelse default_export;
    const exported = App.create(b, .{
        .name = description.name,
        .engine_builder = engine.builder,
        .installation_kind = export_kind,
        .install_step_name = b.fmt("export-{s}", .{description.name}),
        .app_module = program,
        .assets = asset_info,
        .gfx_backend = .vulkan,
        .macos_info_plist = .{ .generated = bundle },
    });
    b.step("export", b.fmt("Package {s} to ship, under --prefix", .{description.name})).dependOn(exported.install());

    // `zig build asset-reg -- …`: never part of the default build — it writes a committed file, and
    // the artifact graph is read from `registry.json` at configure time (`build/CLAUDE.md`).
    b.step("asset-reg", "Add, set, remove or list assets in registry.json").dependOn(asset_pipeline.registryCommand(b, tools.asset_registry, registry));

    // The game as a dynamic library: a root of the build's own exporting it (`application.library`),
    // its log forwarded to whoever loads it. Installed to `lib/`.
    const library_root = b.addWriteFiles().add("game_library.zig",
        \\//! Generated by `egg9.project.add`: the game as a library its host loads (`application.library`).
        \\const application = @import("application");
        \\pub const std_options = application.library.std_options;
        \\comptime {
        \\    application.library.exportGame(@import("game").Game);
        \\}
        \\
    );
    const library = b.addLibrary(.{
        .name = description.name,
        .linkage = .dynamic,
        .root_module = b.createModule(.{
            .root_source_file = library_root,
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "application", .module = engine.module("application") },
                .{ .name = "game", .module = game },
            },
        }),
    });
    b.step("game-library", b.fmt("Build {s} as a library for its editor to load", .{description.name})).dependOn(&b.addInstallArtifact(library, .{}).step);

    const editor_tests = editor_build.add(b, engine.builder, .{
        .name = description.name,
        .bundle_identifier = description.bundle_identifier,
        .game_library = library,
        .registry_path = registry,
        .scene_path = projectPath(b, options.root, description.first_scene),
        .game_install_step = b.fmt("install-{s}", .{description.name}),
        .game_executable = b.pathJoin(&.{ "bin", app.exe.out_filename }),
        .tools = tools,
    });
    return .{ .game = game, .app = app, .library = library, .editor_tests = editor_tests };
}

/// `path`, a project's, from the build root.
fn projectPath(b: *std.Build, root: []const u8, path: []const u8) []const u8 {
    if (root.len == 0) return path;
    return b.pathJoin(&.{ root, path });
}

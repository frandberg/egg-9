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
//! - `zig build editor` — egg-9's editor (`editor/build.zig`), run on the project;
//! - `zig build asset-reg -- …`, the registry tool on the project's registry;
//! - `zig build game-library` — the game as a dynamic library, for an editor to load and reload as its
//!   code changes (`application.library`); never what `run`, `install` or `export` ship.
//!
//! The project's own files are the caller's: `b.path`, from the project's root. Everything of the
//! engine's — its modules, the editor's sources and fonts — is reached through `Engine.builder`, the
//! dependency's builder, never by a path into egg-9.

const std = @import("std");
const App = @import("../app/App.zig");
const asset_pipeline = @import("../assets/assets.zig");
const fingerprint = @import("../internal/fingerprint.zig");
const editor_build = @import("../../editor/build.zig");

/// What a project is: its `project.zon` (`src/assets/format/Project.zig`, which the editor reads too).
/// Paths are relative to the project's root.
pub const Description = @import("../../src/assets/format/Project.zig");

/// The engine a project is built on: whose builder holds its modules, and its build tools.
pub const Engine = struct {
    /// The builder that ran egg-9's `build()`: the dependency's.
    builder: *std.Build,
    tools: asset_pipeline.Tools,
    /// The fingerprint tool, for the fingerprint the game library carries (`internal/fingerprint.zig`).
    fingerprint: std.Build.LazyPath,

    /// The engine of an egg-9 dependency, as `b.dependency("egg_9", …)` returns it.
    pub fn fromDependency(dep: *std.Build.Dependency) Engine {
        return .{ .builder = dep.builder, .tools = .get(dep), .fingerprint = dep.artifact(asset_pipeline.artifact_names.fingerprint).getEmittedBin() };
    }

    /// One of the engine's public modules, by the name a consumer would `dep.module` it by.
    fn module(self: Engine, name: []const u8) *std.Build.Module {
        return self.builder.modules.get(name) orelse std.debug.panic("egg-9 has no module '{s}'; was its build() run?", .{name});
    }
};

pub const Options = struct {
    engine: Engine,
    description: Description,
};

/// What `add` made, for a build that wants more of it.
pub const Added = struct {
    /// `Game`, the app, as a module: what the editor plays.
    game: *std.Build.Module,
    app: App,
    /// The game as a dynamic library (`game-library`).
    library: *std.Build.Step.Compile,
};

/// Adds the project's game, app, export, editor, `asset-reg` and game library to `b`, as the module
/// documentation lists them.
pub fn add(b: *std.Build, options: Options) Added {
    const engine = options.engine;
    const description = options.description;
    const tools = engine.tools;
    // The engine's target and mode: what its modules were built for, which a consumer chose when it
    // asked for the dependency.
    const engine_module = engine.module("egg-9");
    const target = engine_module.resolved_target.?;
    const optimize = engine_module.optimize.?;
    const registry = description.registry;

    // Every asset, sprite and tagged entity named, so a rename breaks the build. One module, imported
    // by the game: two anonymous imports of one generated file are two modules (`build/CLAUDE.md`).
    const asset_names = b.createModule(.{
        .root_source_file = asset_pipeline.assetNames(b, tools.asset_registry, registry),
        .imports = &.{.{ .name = "asset", .module = engine.module("asset") }},
    });
    const game = b.createModule(.{
        .root_source_file = b.path(description.game),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "egg-9", .module = engine_module },
            .{ .name = "application", .module = engine.module("application") },
            .{ .name = "asset_names", .module = asset_names },
        },
    });
    const program = b.createModule(.{
        .root_source_file = b.path(description.program),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "application", .module = engine.module("application") },
            .{ .name = "game", .module = game },
            // For the scene the game starts on (`Desc.start_scene`).
            .{ .name = "asset_names", .module = asset_names },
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
    b.step("run", b.fmt("Run {s}", .{description.name})).dependOn(&run.step);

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

    // The game as a dynamic library: a root of the build's own exporting it (`application.library`)
    // with the fingerprint made for it, its log forwarded to whoever loads it. Installed to `lib/`.
    const library_root = b.addWriteFiles().add("game_library.zig",
        \\//! Generated by `egg9.project.add`: the game as a library its host loads (`application.library`).
        \\const application = @import("application");
        \\pub const std_options = application.library.std_options;
        \\comptime {
        \\    application.library.exportGame(@import("game").Game, @import("fingerprint").fingerprint);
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
    library.root_module.addAnonymousImport("fingerprint", .{ .root_source_file = fingerprint.makeFingerprint(b, engine.fingerprint, engine.builder, target, optimize) });
    const library_install = b.addInstallArtifact(library, .{});
    b.step("game-library", b.fmt("Build {s} as a library for the editor to load", .{description.name})).dependOn(&library_install.step);

    // The editor, the same for every project, run on this one: its game and its library installed first,
    // where the editor reads them (`asset.Project.findInstalled`).
    const editor = editor_build.add(b, engine.builder, tools, engine.fingerprint);
    const editor_install = editor.install();
    b.getInstallStep().dependOn(editor_install);
    b.getInstallStep().dependOn(&library_install.step);
    const run_editor = b.addRunArtifact(editor.exe);
    run_editor.step.dependOn(editor_install);
    run_editor.step.dependOn(install_step);
    run_editor.step.dependOn(&library_install.step);
    run_editor.addArg(b.root.joinString(b.allocator, "") catch @panic("OOM"));
    run_editor.addPassthruArgs();
    b.step("editor", b.fmt("Run the editor on {s}", .{description.name})).dependOn(&run_editor.step);

    return .{ .game = game, .app = app, .library = library };
}

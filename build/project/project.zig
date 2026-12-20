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
//! - the game (`game`, its `asset_names`), the program around it, and the app — `run`, `install`,
//!   `-Dkind` choosing how it is installed;
//! - the export — `export`, the app installed `portable` under `--prefix`, the game compiled in;
//! - each on the GPU backend and window system its target has: Metal on Cocoa on macOS;
//! - `asset-reg -- …`, the registry tool on the project's registry;
//! - `game-library` — the game as a dynamic library, for an editor to load and reload as its
//!   code changes (`application.library`); never what `run`, `install` or `export` ship.
//!
//! **Each runs the editor's build tools**, which the editor and its `egg9` pass as options
//! (`findEditorTools`); a step that runs one refuses without them, naming where they come from.
//!
//! The project's own files are the caller's: `b.path`, from the project's root. Everything of the
//! engine's — its modules and its tools — is reached through `Engine`, from the dependency, never
//! by a path into egg-9.

const std = @import("std");
const App = @import("../app/App.zig");
const asset_pipeline = @import("../assets/assets.zig");
const fingerprint = @import("../internal/fingerprint.zig");
const modules = @import("../internal/modules.zig");

/// What a project is: its `project.zon` (`src/assets/format/Project.zig`, which the editor reads too).
/// Paths are relative to the project's root.
pub const Description = @import("../../src/assets/format/Project.zig");

/// The engine a project is built on: whose builder holds its modules.
pub const Engine = struct {
    /// The builder that ran egg-9's `build()`: the dependency's.
    builder: *std.Build,

    /// The engine of an egg-9 dependency, as `b.dependency("egg_9", …)` returns it.
    pub fn fromDependency(dep: *std.Build.Dependency) Engine {
        return .{ .builder = dep.builder };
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

/// Adds the project's game, app, export, `asset-reg` and game library to `b`, as the module
/// documentation lists them.
pub fn add(b: *std.Build, options: Options) Added {
    const engine = options.engine;
    const description = options.description;
    const editor_tools = findEditorTools(b, description.name);
    const tools = editor_tools.assets;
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
    // The platform's modules, their bindings generated by the editor's darwin tools rather than by
    // tools compiled in every project's cache. One set for the game and its export alike.
    const platform = modules.createPlatform(engine.builder, target, optimize, editor_tools.darwin);
    const platform_modules: []const std.Build.Module.Import = if (platform) |made| b.allocator.dupe(std.Build.Module.Import, &made.imports()) catch @panic("OOM") else &.{};

    const kind = b.option(App.InstallationKind, "kind", "How to install the game: default, or portable to run anywhere") orelse .default;
    const app = App.create(b, .{
        .name = description.name,
        .engine_builder = engine.builder,
        .installation_kind = kind,
        .app_module = program,
        .assets = asset_info,
        .platform_modules = platform_modules,
        .macos_info_plist = .{ .generated = bundle },
    });
    const install_step = app.install();
    b.getInstallStep().dependOn(install_step);
    const run = b.addRunArtifact(app.exe);
    run.step.dependOn(install_step);
    run.addPassthruArgs();
    b.step("run", b.fmt("Run {s}", .{description.name})).dependOn(&run.step);

    // The export: the same program, packaged to ship. Its own executable, since where its assets sit is
    // compiled in (`install_options`); built only when `export` is asked for.
    const exported = App.create(b, .{
        .name = description.name,
        .engine_builder = engine.builder,
        .installation_kind = .portable,
        .install_step_name = b.fmt("export-{s}", .{description.name}),
        .app_module = program,
        .assets = asset_info,
        .platform_modules = platform_modules,
        .macos_info_plist = .{ .generated = bundle },
    });
    b.step("export", b.fmt("Package {s} to ship, under --prefix", .{description.name})).dependOn(exported.install());

    // `zig build asset-reg -- …`: never part of the default build — it writes a committed file, and
    // the artifact graph is read from `registry.json` at configure time (`build/CLAUDE.md`).
    b.step("asset-reg", "Add, set, remove or list assets in registry.json").dependOn(asset_pipeline.registryCommand(b, tools.asset_registry, registry));

    // The game as a dynamic library: a root of the build's own exporting it (`application.library`)
    // with the fingerprint made for it, its log forwarded to whoever loads it. Installed to `lib/`.
    const library_root = b.addWriteFiles().add("game_library.zig",
        \\//! Generated by `egg9.project.add`: the game as a library its host loads (`application.library`),
        \\//! with its own components described (`Game.GameComponents`, none when it declares none).
        \\const application = @import("application");
        \\const Game = @import("game").Game;
        \\const GameComponents = if (@hasDecl(Game, "GameComponents")) Game.GameComponents else struct {};
        \\pub const std_options = application.library.std_options;
        \\comptime {
        \\    application.library.exportGame(Game, @import("fingerprint").fingerprint, @import("egg-9").scene.GameComponents.describe(GameComponents));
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
                .{ .name = "egg-9", .module = engine_module },
                .{ .name = "game", .module = game },
            },
        }),
    });
    library.root_module.addAnonymousImport("fingerprint", .{ .root_source_file = fingerprint.makeFingerprint(b, editor_tools.fingerprint, engine.builder, target, optimize) });
    const library_install = b.addInstallArtifact(library, .{});
    b.step("game-library", b.fmt("Build {s} as a library for the editor to load", .{description.name})).dependOn(&library_install.step);
    b.getInstallStep().dependOn(&library_install.step);

    return .{ .game = game, .app = app, .library = library };
}

/// The build tools a project's build runs: the editor's, which it passes to every build it runs as
/// `-D<tool>=<path>`, each the full path of its executable, named as egg-9 names them
/// (`assets.artifact_names`). A project builds no tools of its own. A tool not passed is a path whose
/// step fails the build, naming what is missing and where the tools come from, so only a step that
/// runs one fails.
fn findEditorTools(b: *std.Build, project_name: []const u8) struct {
    assets: asset_pipeline.Tools,
    fingerprint: std.Build.LazyPath,
    darwin: modules.DarwinTools,
} {
    const names = [_][]const u8{
        asset_pipeline.artifact_names.shader_compiler,
        asset_pipeline.artifact_names.shader_converter,
        asset_pipeline.artifact_names.asset_registry,
        asset_pipeline.artifact_names.asset_baker,
        asset_pipeline.artifact_names.fingerprint,
        asset_pipeline.artifact_names.darwin_extractor,
        asset_pipeline.artifact_names.darwin_generator,
    };
    var given: [names.len]?std.Build.LazyPath = undefined;
    var missing: std.ArrayList(u8) = .empty;
    for (names, &given) |name, *path| {
        path.* = b.option(std.Build.LazyPath, name, b.fmt("The editor's {s}: passed by the editor and egg9, never by hand", .{name}));
        if (path.* == null) missing.print(b.allocator, "{s}-D{s}", .{ if (missing.items.len == 0) "" else ", ", name }) catch @panic("OOM");
    }
    var paths: [names.len]std.Build.LazyPath = undefined;
    if (missing.items.len > 0) {
        const fail = b.addFail(b.fmt(
            "{s} was built without {s}. egg-9's build tools come from its editor, which passes them to every build it runs: " ++
                "open the project in the editor, or build it with `egg9 build <project> …`, installed beside the editor",
            .{ project_name, missing.items },
        ));
        for (names, given, &paths) |name, maybe, *path| path.* = maybe orelse missing: {
            const files = b.addWriteFiles();
            files.step.dependOn(&fail.step);
            break :missing files.add(name, "");
        };
    } else for (given, &paths) |maybe, *path| {
        path.* = maybe.?;
    }
    return .{
        .assets = .{ .shader_compiler = paths[0], .shader_converter = paths[1], .asset_registry = paths[2], .asset_baker = paths[3] },
        .fingerprint = paths[4],
        .darwin = .{ .extractor = paths[5], .generator = paths[6] },
    };
}

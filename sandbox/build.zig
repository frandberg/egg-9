//! The sandbox example's build.
//!
//! Built by the engine's own `build.zig` so that engine and example move together — one `zig build`
//! rebuilds both. That is a convenience of living in this repo, **not** the intended shape for a
//! real project: a downstream consumer declares egg-9 in its `build.zig.zon` and reaches it via
//! `@import("egg_9")` plus `b.dependency`. That path is real and has been exercised; see the note
//! in CLAUDE.md.
//!
//! To keep the two honest, this file still goes only through the engine's **public** build API —
//! the same `App` and `assets` a consumer sees — rather than reaching into `build/` internals. The
//! single difference is how it gets a handle on the engine: `Modules` passed in directly, where a
//! consumer would call `b.dependency(...)`.

const std = @import("std");

/// The engine's `build.zig` namespace: its build-time API. A consumer writes `@import("egg_9")`
/// for the same thing.
const egg9 = @import("../build.zig");
const App = egg9.App;
const assets = egg9.assets;
const modules = @import("../build/internal/modules.zig");

const mac_os_bundle_config = App.MacOSBundleConfig{
    .bundle_identifier = "dev.frandberg.egg-9.sandbox",
    .bundle_name = "Sandbox",
};

const registry_path_str = "sandbox/assets/registry.json";

/// What building the sandbox produced that something else may build on: the game as a module, where
/// its asset registry is, and the scene it starts in. The root build hands these to the editor
/// (`editor.Project`); the sandbox does not declare the editor's shape.
pub const Built = struct {
    /// The game's name and bundle identifier, which an editor built for it is named after.
    name: []const u8,
    bundle_identifier: []const u8,
    /// The game as a module whose root file is the game type, which names its components.
    game_module: *std.Build.Module,
    registry_path: []const u8,
    /// The starting scene's *source*, relative to the build root.
    level_source_path: []const u8,
};

pub fn add(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    engine_modules: modules.Modules,
) Built {
    const installation_kind = b.option(App.InstallationKind, "SBInstallKind", "How to install the Sandbox app") orelse .default;

    // Artifacts and the manifest are produced and installed by `addInstallApp` below — there is no
    // separate asset step to keep in step with it. What *is* installed differs by kind: a default
    // build installs only `manifest.json` and leaves the artifacts in the build cache.
    // A consumer would write `assets.Tools.get(dep)`; in-tree the artifacts are already to hand.
    const tools: assets.Tools = .{
        .shader_compiler = engine_modules.shader_compiler,
        .asset_tool = engine_modules.asset_tool,
    };

    // Names every registry asset as a typed handle, so `asset_names.platformer` is a compile
    // error if the asset is renamed or removed — rather than an `AssetNotFound` at run time.
    //
    // **One module, imported by both the game and the program.** Two `addAnonymousImport`s of the same
    // generated file would make two modules with one root file, which is a compile error in any
    // compilation that reaches both — the sandbox's, and the editor's through the game.
    const asset_names = b.createModule(.{
        .root_source_file = assets.assetNames(b, tools.asset_tool, registry_path_str),
        .imports = &.{.{ .name = "asset", .module = engine_modules.asset }},
    });

    // The game, apart from the program: what the shell below runs, and what the editor hosts to play
    // the scene it is editing. See `engine.applet`.
    const game_module = b.createModule(.{
        .root_source_file = b.path("sandbox/src/game/Game.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "egg-9", .module = engine_modules.engine },
            .{ .name = "asset_names", .module = asset_names },
        },
    });

    // The program: the engine's default shell around the game.
    const sandbox_module = b.createModule(.{
        .root_source_file = b.path("sandbox/src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "application", .module = engine_modules.application },
            .{ .name = "shell", .module = engine_modules.shell },
            .{ .name = "game", .module = game_module },
            .{ .name = "asset_names", .module = asset_names },
        },
    });

    // The registry is authored here, not declared in Zig — `zig build asset-reg -- add …`. Opt-in
    // and never part of the default graph: it writes a committed source file, and the artifact graph
    // below is built from `registry.json` at configure time, so an asset added by the tool is
    // visible to the *next* `zig build`.
    const asset_registry_step = b.step("asset-reg", "Add, set, remove or list assets in registry.json");
    asset_registry_step.dependOn(assets.registryCommand(b, tools.asset_tool, registry_path_str));

    const app = App.create(b, .{
        .name = "Sandbox",
        .engine_builder = b,
        .installation_kind = installation_kind,
        .app_module = sandbox_module,
        .assets = .{
            .tools = tools,
            .registry_path = registry_path_str,
        },
        .gfx_backend = .vulkan,
        .macos_info_plist = .{ .generated = mac_os_bundle_config },
    });

    const install_step = app.install();
    b.getInstallStep().dependOn(install_step);

    const run_step = b.step("sandbox", "Run the sandbox app");

    const run_cmd = b.addRunArtifact(app.exe);
    run_step.dependOn(&run_cmd.step);

    run_cmd.step.dependOn(install_step);

    run_cmd.addPassthruArgs();

    return .{
        .name = mac_os_bundle_config.bundle_name,
        .bundle_identifier = mac_os_bundle_config.bundle_identifier,
        .game_module = game_module,
        .registry_path = registry_path_str,
        .level_source_path = "sandbox/assets/scenes/level.json",
    };
}

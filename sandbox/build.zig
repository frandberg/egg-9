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

/// What the sandbox hands the editor: the game's side of the editor contract.
pub const Project = struct {
    scene_module: *std.Build.Module,
    registry_path: []const u8,
    scene_path: []const u8,
};

pub fn add(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    engine_modules: modules.Modules,
) Project {
    const installation_kind = b.option(App.InstallationKind, "SBInstallKind", "How to install the Sandbox app") orelse .default;

    const sandbox_module = b.createModule(.{
        .root_source_file = b.path("sandbox/src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "egg-9", .module = engine_modules.engine }},
    });

    // Artifacts and the manifest are produced and installed by `addInstallApp` below — there is no
    // separate asset step to keep in step with it. What *is* installed differs by kind: a default
    // build installs only `manifest.json` and leaves the artifacts in the build cache.
    // A consumer would write `assets.Tools.get(dep)`; in-tree the artifacts are already to hand.
    const tools: assets.Tools = .{
        .shader_compiler = engine_modules.shader_compiler,
        .asset_tool = engine_modules.asset_tool,
    };

    // Names every registry asset as a typed handle, so `asset_names.test_texture` is a compile
    // error if the asset is renamed or removed — rather than an `AssetNotFound` at run time.
    sandbox_module.addAnonymousImport("asset_names", .{
        .root_source_file = assets.assetNames(b, tools.asset_tool, registry_path_str),
        .imports = &.{.{ .name = "asset", .module = engine_modules.asset }},
    });

    // The registry is authored here, not declared in Zig — `zig build asset-reg -- add …`. Opt-in
    // and never part of the default graph: it writes a committed source file, and the artifact graph
    // below is built from `registry.json` at configure time, so an asset added by the tool is
    // visible to the *next* `zig build`.
    const asset_registry_step = b.step("asset-reg", "Add, set, remove or list assets in registry.json");
    asset_registry_step.dependOn(assets.registryCommand(b, tools.asset_tool, registry_path_str));

    // The placeholder art is generated, not drawn by hand — `zig build sandbox-art`. Opt-in for the
    // same reason as `asset-reg`: it writes committed sources. Host-targeted, because it runs during
    // the build. `zigimg` is the sandbox's own dependency here (it happens to share the engine's
    // `build.zig.zon` in-tree; a downstream game would declare it in its own).
    const art_tool = b.addExecutable(.{
        .name = "sandbox-art",
        .root_module = b.createModule(.{
            .root_source_file = b.path("sandbox/tools/art.zig"),
            .target = b.graph.host,
            .optimize = .ReleaseSafe,
            .imports = &.{.{ .name = "zigimg", .module = b.dependency("zigimg", .{ .target = b.graph.host, .optimize = .ReleaseSafe }).module("zigimg") }},
        }),
    });
    const run_art = b.addRunArtifact(art_tool);
    run_art.has_side_effects = true;
    run_art.addDirectoryArg(b.path("sandbox/assets"));
    const art_step = b.step("sandbox-art", "Regenerate the sandbox's placeholder pixel art (writes committed sources)");
    art_step.dependOn(&run_art.step);

    const app = App.create(b, .{
        .name = "Sandbox",
        .engine_builder = b,
        .app_module = sandbox_module,
        .assets = .{
            .tools = tools,
            .registry_path = registry_path_str,
        },
        .gfx_backend = .vulkan,
        .macos_info_plist = .{ .generated = mac_os_bundle_config },
    });

    const install_step = app.install(installation_kind);
    b.getInstallStep().dependOn(install_step);

    const run_step = b.step("sandbox", "Run the sandbox app");

    const run_cmd = b.addRunArtifact(app.exe);
    run_step.dependOn(&run_cmd.step);

    run_cmd.step.dependOn(install_step);

    run_cmd.addPassthruArgs();

    // The authored entity type as a module of its own, so the editor can take it without the rest of
    // the game. The sandbox itself reaches the same file by relative import.
    return .{
        .scene_module = b.createModule(.{
            .root_source_file = b.path("sandbox/src/scene_types.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "egg-9", .module = engine_modules.engine }},
        }),
        .registry_path = registry_path_str,
        .scene_path = "sandbox/assets/scenes/level.json",
    };
}

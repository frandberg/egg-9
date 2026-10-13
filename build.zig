//! The engine's build.
//!
//! Its `pub` declarations below are the package's build-time API: a downstream `build.zig` that
//! does `@import("egg_9")` sees exactly this namespace and nothing else, so anything a consumer
//! needs must be re-exported here. `sandbox/` is the first consumer — see `sandbox/build.zig`.

const std = @import("std");
const modules = @import("build/internal/modules.zig");
const sandbox = @import("sandbox/build.zig");
const editor = @import("editor/build.zig");

/// An application built on the engine, and how it is installed.
pub const App = @import("build/app/App.zig");
/// The asset pipeline, as a *consumer* sees it.
///
/// Declared member by member rather than re-exporting `build/assets/assets.zig`, because that file
/// also holds what `build/app/install.zig` needs — `createArtifacts`, `createManifest`,
/// `artifact_names`, `manifest_file_name` — which are `pub` there only because Zig has no friend
/// visibility. A consumer never calls them: `App.install` is what produces artifacts, and there is
/// deliberately no separate asset step.
///
/// So adding a line here is a decision to support that declaration downstream, not a formality.
pub const assets = struct {
    pub const Tools = asset_pipeline.Tools;
    pub const registryCommand = asset_pipeline.registryCommand;
    pub const assetNames = asset_pipeline.assetNames;
};

const asset_pipeline = @import("build/assets/assets.zig");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const engine_modules = modules.createModules(b, target, optimize);

    const test_step = addTests(b, engine_modules, target, optimize);

    // The example, built from this same script so engine and app move together. A real project
    // consumes egg-9 as a package instead — see `sandbox/build.zig`'s header.
    const sandbox_built = sandbox.add(b, target, optimize, engine_modules);

    // The scene editor, built for the sandbox: it edits the sandbox's authored entities and loads its
    // assets. See `editor/build.zig` for why an editor is built per game.
    const editor_tests = editor.add(b, target, optimize, engine_modules, .{
        .game_module = sandbox_built.game_module,
        .registry_path = sandbox_built.registry_path,
        .scene_path = sandbox_built.level_source_path,
    });
    test_step.dependOn(editor_tests);
}

/// Only the modules that actually have tests today — the rest of the tree is mid-refactor, and a
/// step that can't build is worse than one with narrow coverage. Add modules here as they gain
/// tests.
///
/// Each `addTest` root is a *module*, and a module's tests are not collected by a root that merely
/// imports it — which is why `asset_ops` needs its own line below even though `asset_tool` imports
/// it. Miss that and the step builds, reports success and runs nothing.
fn addTests(b: *std.Build, engine_modules: modules.Modules, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Step {
    const test_step = b.step("test", "Run unit tests (asset formats and registry ops, the asset pipeline on its fixtures, uuids, atlas rects, CLI flags, maths, draw order and culling, scenes, physics, the asset manager, the ImGui integration)");
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.asset })).step);
    // `utils` for `uuid.zig`, which moved here from `asset` — without this its tests build and
    // never run.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.utils })).step);
    // `core` for `assets/Atlas.zig`: the pixels-to-texcoords conversion, where the atlas rotation
    // and trim conventions actually live. Everything else in `core` is interface declarations.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.core })).step);
    // `engine` for `BatchRenderer`'s draw order and view culling, and `Orthographic`'s world
    // bounds — all pure enough to test without a GPU, which is otherwise the only way to construct
    // a renderer.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.engine })).step);
    // `asset_tool` for the `add` flag parsing, which is generated from `MetaData`'s own fields and
    // is the one part of the tool with logic rather than plumbing. Its root module is already
    // host-targeted, which is what `addTest` needs.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.asset_tool.root_module })).step);
    // `asset_ops` separately: a module's tests are not collected by a root that imports it, so
    // `asset_tool`'s step above does not reach the shared registry operations.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.asset_ops })).step);
    // `math` for `Vector`/`Matrix`/`Transform` — fourteen tests that nothing ran, since `math` was not
    // a root here and `engine` merely imports it. Exactly the trap the paragraph above describes, and it
    // needed the `test {}` block in `math/root.zig` too: a test step alone collected zero.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.math })).step);
    // `application` for `reflect`'s app creation: that an app is initialised where it lives.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.application })).step);
    // The asset manager, headless: everything that does not upload works without a GPU, so this needs
    // no device and belongs in `test` rather than beside the device steps below.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.runtime_tests })).step);
    // The ImGui integration's device-free parts: key and cursor mapping, clip-rect conversion, texture
    // ids, inspector type recognition. Links Dear ImGui through `dear_imgui_zig`.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.imgui })).step);
    // The asset pipeline end to end, on fixtures of its own (`tests/assets/`): the real
    // `createArtifacts` and `createManifest` over a registry that is no app's, checked by
    // `tests/assets/pipeline.zig`. The fixtures were the sandbox's — two textures and two shaders
    // nothing loaded, kept in a sample game so the build had something to compile.
    const fixture_registry = "tests/assets/registry.json";
    const fixture_artifacts = asset_pipeline.createArtifacts(b, engine_modules.shader_compiler, fixture_registry, optimize);
    const fixture_options = b.addOptions();
    fixture_options.addOptionPathDirectory("artifact_root", fixture_artifacts);
    fixture_options.addOptionPath("manifest", asset_pipeline.createManifest(b, engine_modules.asset_tool, fixture_registry, fixture_artifacts));
    const pipeline_tests = b.createModule(.{
        .root_source_file = b.path("tests/assets/pipeline.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "asset", .module = engine_modules.asset },
            .{ .name = "fixtures", .module = fixture_options.createModule() },
        },
    });
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = pipeline_tests })).step);

    // The two device-backed steps. **Never dependencies of `test`**: they need a Vulkan device and,
    // on macOS, `VULKAN_SDK`, and a machine without either must still get a green `zig build test`.
    // Without a device they skip with a printed reason rather than fail — see `src/vulkan/tests/harness.zig`.
    const gpu_step = b.step("test-gpu", "Run Vulkan backend tests against a real headless device (needs VULKAN_SDK on macOS)");
    gpu_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.gpu_tests.vulkan })).step);

    // Not folded into `test-gpu`: the golden test is a different root (the engine sits above
    // `vulkan`, which cannot import it), and it reads and writes reference images on disk.
    const golden_step = b.step("test-golden", "Render fixed scenes headlessly and compare them against tests/rendering/references/ (EGG9_UPDATE_GOLDEN=1 rewrites them)");
    const golden_run = b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.gpu_tests.golden }));
    // The references are read relative to the working directory, so pin it to the repo root rather
    // than wherever `zig build` happened to be invoked from.
    golden_run.setCwd(b.path("."));
    // A rewrite or a failure must actually re-render: a cached "passed" against references that have
    // since changed on disk proves nothing.
    golden_run.has_side_effects = true;
    golden_step.dependOn(&golden_run.step);

    // The ImGui renderer, same shape: its own root because it needs `imgui_integration`.
    const imgui_golden_run = b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.gpu_tests.imgui_golden }));
    imgui_golden_run.setCwd(b.path("."));
    imgui_golden_run.has_side_effects = true;
    golden_step.dependOn(&imgui_golden_run.step);

    // Benchmarks: run on demand, never part of `test`. Timed code is the engine module as configured,
    // so run with `--release=fast`; the benchmark refuses to run otherwise.
    const bench_physics = b.addExecutable(.{
        .name = "bench-physics",
        .root_module = b.createModule(.{
            .root_source_file = b.path("bench/physics.zig"),
            .target = engine_modules.engine.resolved_target,
            .optimize = engine_modules.engine.optimize,
            .imports = &.{.{ .name = "egg-9", .module = engine_modules.engine }},
        }),
    });
    const bench_physics_step = b.step("bench-physics", "Time World.findContacts on static and moving worlds (use --release=fast)");
    bench_physics_step.dependOn(&b.addRunArtifact(bench_physics).step);

    return test_step;
}

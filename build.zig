//! The engine's build.
//!
//! Its `pub` declarations below are the package's build-time API: a downstream `build.zig` that
//! does `@import("egg_9")` sees exactly this namespace and nothing else, so anything a consumer
//! needs must be re-exported here. `examples/` holds projects built through it, each depending on this
//! checkout by path as a user's project does.

const std = @import("std");
const modules = @import("build/internal/modules.zig");
const editor_build = @import("editor/build.zig");

/// An application built on the engine, and how it is installed.
pub const App = @import("build/app/App.zig");
/// A project — a game made with egg-9 — and everything built from it: the app, its export, its editor.
pub const project = @import("build/project/project.zig");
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

    // A project depending on egg-9 runs this too, through `b.dependency`: it gets the engine — its
    // modules, its tools — and nothing of this repository's own: no tests. Those read files a fetched
    // package does not carry (`tests/assets/`), and configuring them costs every consumer's configure.
    const is_root = b.dep_prefix.len == 0;
    const engine_modules = modules.createModules(b, target, optimize, is_root);
    if (!is_root) return;

    const test_step = addTests(b, engine_modules, engine_modules.tests.?);
    // The editor's own logic, needing no project (`editor/build.zig`).
    test_step.dependOn(editor_build.addTests(b));

    addProjectSteps(b, engine_modules.project_init);
    addDocs(b, engine_modules);
}

/// `zig build docs`: the API reference a game is written against, from the doc comments, installed to
/// `zig-out/docs/` — the engine (with what it forwards: `math`, `utils`, the `asset` vocabulary and
/// `core`'s interfaces) and the app contract. Served over HTTP to read, since autodoc loads wasm:
/// `python3 -m http.server -d zig-out/docs`. Root-only, never part of the default build.
fn addDocs(b: *std.Build, engine_modules: modules.Modules) void {
    const root = b.addWriteFiles().add("egg9.zig",
        \\//! egg-9: the engine a game is built with (`engine`), and the contract a game implements to be run
        \\//! (`application`).
        \\pub const engine = @import("egg-9");
        \\pub const application = @import("application");
        \\
    );
    const docs = b.addObject(.{
        // Not `egg-9`, the engine's module, which the reference would then show as one with this root.
        .name = "egg9",
        .root_module = b.createModule(.{
            .root_source_file = root,
            .target = engine_modules.engine.resolved_target.?,
            .optimize = engine_modules.engine.optimize.?,
            .imports = &.{
                .{ .name = "egg-9", .module = engine_modules.engine },
                .{ .name = "application", .module = engine_modules.application },
            },
        }),
    });
    const install = b.addInstallDirectory(.{ .source_dir = docs.getEmittedDocs(), .install_dir = .prefix, .install_subdir = "docs" });
    b.step("docs", "Generate the API reference into zig-out/docs (serve it: python3 -m http.server -d zig-out/docs)").dependOn(&install.step);
}

/// `new-project`, the generator as typed, and `test-project`, a generated project built against this
/// checkout. Root-only: a project's own build has no use for either.
fn addProjectSteps(b: *std.Build, project_init: *std.Build.Step.Compile) void {
    // Where the project points at egg-9 from: this checkout. A string, not a directory argument, which
    // would hash the whole tree into the step's cache key.
    const engine_flag = b.fmt("--engine={s}", .{b.root.joinString(b.allocator, "") catch @panic("OOM")});

    // `zig build new-project -- <dir> --name=<Name>`: run in the invoking shell's directory, so `<dir>`
    // is relative to where it was typed.
    const new_project = b.addRunArtifact(project_init);
    new_project.addPassthruArgs();
    new_project.addArg(engine_flag);
    b.step("new-project", "Make a new project: zig build new-project -- <dir> --name=<Name>").dependOn(&new_project.step);

    // A project generated into the cache, then built as its author would build it — its game, its
    // editor (`install`), its export and its game as a library — on this checkout by path. What being a dependency of a real
    // project means, checked end to end; never part of `test`, since it builds two apps and an editor.
    const generate = b.addRunArtifact(project_init);
    const project_root = generate.addOutputDirectoryArg("project");
    generate.addArgs(&.{ "--name=TestProject", "--bundle-identifier=dev.egg9.test-project" });
    generate.addArg(engine_flag);
    const build_project = b.addSystemCommand(&.{ b.graph.zig_exe, "build", "install", "export", "game-library", "--prefix" });
    _ = build_project.addOutputDirectoryArg("zig-out");
    build_project.setCwd(project_root);
    // Its inputs are the engine's sources, which this step cannot list: always run, and let the
    // project's own build decide what is out of date.
    build_project.has_side_effects = true;
    const test_project = b.step("test-project", "Generate a project and build it and every example — game, editor, export — against this checkout");
    test_project.dependOn(&build_project.step);

    // Each example, built the same way: a project like the generated one, depending on this checkout by
    // path, with content of its own.
    for (examples) |example| {
        const build_example = b.addSystemCommand(&.{ b.graph.zig_exe, "build", "install", "export", "game-library", "--prefix" });
        _ = build_example.addOutputDirectoryArg("zig-out");
        build_example.setCwd(b.path(example));
        build_example.has_side_effects = true;
        test_project.dependOn(&build_example.step);
    }
}

/// The example projects, each a directory with its own `build.zig` on this checkout by path.
const examples = [_][]const u8{"examples/platformer"};

/// Only the modules that actually have tests today — the rest of the tree is mid-refactor, and a
/// step that can't build is worse than one with narrow coverage. Add modules here as they gain
/// tests.
///
/// Each `addTest` root is a *module*, and a module's tests are not collected by a root that merely
/// imports it — which is why `registry_ops` needs its own line below even though `asset_registry` imports
/// it. Miss that and the step builds, reports success and runs nothing.
fn addTests(b: *std.Build, engine_modules: modules.Modules, roots: modules.TestRoots) *std.Build.Step {
    const test_step = b.step("test", "Run unit tests (asset formats and registry ops, the asset pipeline on its fixtures, uuids, atlas rects, CLI flags, maths, draw order and culling, scenes, physics, the asset manager, the ImGui integration)");
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.asset })).step);
    // `utils` for `uuid.zig`, which moved here from `asset` — without this its tests build and
    // never run.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.utils })).step);
    // `core` for what in it is logic rather than interface: the atlas's pixels-to-texcoords conversion
    // (where its rotation and trim conventions live), texel and mip chain sizes, and the input fold.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.core })).step);
    // `engine` for everything in it that needs no device: the sprite pass's draw order and culling,
    // the cameras, physics, tilemaps, entities and scenes — a renderer itself needs a GPU to construct.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.engine })).step);
    // `asset_registry` for the `add` flag parsing, which is generated from `MetaData`'s own fields and
    // is the one part of the tool with logic rather than plumbing. Its root module is already
    // host-targeted, which is what `addTest` needs.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.asset_registry.root_module })).step);
    // `registry_ops` separately: a module's tests are not collected by a root that imports it, so
    // `asset_registry`'s step above does not reach the shared registry operations.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.registry_ops })).step);
    // `asset_baker` for its packer. Host-targeted like the registry tool, and linking the C shim it
    // bakes through; the bake itself is checked end to end by the pipeline's fixture font below.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.asset_baker.root_module })).step);
    // The project generator: names, the fingerprint, substitution, and a new project's files parsed.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.project_init.root_module })).step);
    // `math` for `Vector`/`Matrix`/`Transform` — fourteen tests that nothing ran, since `math` was not
    // a root here and `engine` merely imports it. Exactly the trap the paragraph above describes, and it
    // needed the `test {}` block in `math/root.zig` too: a test step alone collected zero.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.math })).step);
    // `application` for `Hosted` and `check`: an app initialised where it lives, its declaration checked.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.application })).step);
    // The asset manager, headless: everything that does not upload works without a GPU, so this needs
    // no device and belongs in `test` rather than beside the device steps below.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = roots.runtime })).step);
    // The ImGui integration's device-free parts: key and cursor mapping, clip-rect conversion, texture
    // ids, inspector type recognition. Links Dear ImGui through `dear_imgui_zig`.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.imgui })).step);
    // The asset pipeline end to end, on fixtures of its own (`tests/assets/`).
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = roots.asset_pipeline })).step);
    // The engine's `AssetSet` and scene format against the runtime's real asset manager: tests that
    // cross modules, under `tests/` (root `CLAUDE.md`, Testing).
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = roots.asset_set })).step);

    // The two device-backed steps. **Never dependencies of `test`**: they need a Vulkan device and,
    // on macOS, `VULKAN_SDK`, and a machine without either must still get a green `zig build test`.
    // Without a device they skip with a printed reason rather than fail — see `src/vulkan/tests/harness.zig`.
    const gpu_step = b.step("test-gpu", "Run Vulkan backend tests against a real headless device (needs VULKAN_SDK on macOS)");
    gpu_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = roots.gpu.vulkan })).step);

    // Not folded into `test-gpu`: the golden test is a different root (the engine sits above
    // `vulkan`, which cannot import it), and it reads and writes reference images on disk.
    const golden_step = b.step("test-golden", "Render fixed scenes headlessly and compare them against tests/rendering/references/ (EGG9_UPDATE_GOLDEN=1 rewrites them)");
    const golden_run = b.addRunArtifact(b.addTest(.{ .root_module = roots.gpu.golden }));
    // The references are read relative to the working directory, so pin it to the repo root rather
    // than wherever `zig build` happened to be invoked from.
    golden_run.setCwd(b.path("."));
    // A rewrite or a failure must actually re-render: a cached "passed" against references that have
    // since changed on disk proves nothing.
    golden_run.has_side_effects = true;
    golden_step.dependOn(&golden_run.step);

    // The ImGui renderer, same shape: its own root because it needs `imgui_integration`.
    const imgui_golden_run = b.addRunArtifact(b.addTest(.{ .root_module = roots.gpu.imgui_golden }));
    imgui_golden_run.setCwd(b.path("."));
    imgui_golden_run.has_side_effects = true;
    golden_step.dependOn(&imgui_golden_run.step);

    // Benchmarks: run on demand, never part of `test`. Timed code is the engine module as configured,
    // so run with `--release=fast`; the benchmark refuses to run otherwise.
    const bench_physics = b.addExecutable(.{ .name = "bench-physics", .root_module = roots.bench_physics });
    const bench_physics_step = b.step("bench-physics", "Time World.findContacts on static and moving worlds (use --release=fast)");
    bench_physics_step.dependOn(&b.addRunArtifact(bench_physics).step);

    return test_step;
}

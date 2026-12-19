//! The engine's build.
//!
//! Its `pub` declarations below are the package's build-time API: a downstream `build.zig` that
//! does `@import("egg_9")` sees exactly this namespace and nothing else, so anything a consumer
//! needs must be re-exported here. The examples are a project of their own, cloned by `test-project`
//! (`examples_commit`).

const std = @import("std");
const modules = @import("build/internal/modules.zig");
const imgui_build = @import("build/internal/imgui.zig");
const shaders = @import("build/internal/shaders.zig");
const editor_build = @import("editor/build.zig");

/// An application built on the engine, and how it is installed.
pub const App = @import("build/app/App.zig");
/// A project — a game made with egg-9 — and everything built from it: the app, its export, its game library.
pub const project = @import("build/project/project.zig");
/// The asset pipeline, as a project's `build.zig` sees it: the tools it runs (`Tools`), the
/// `asset-reg` command (`registryCommand`) and the generated asset names (`assetNames`). Artifacts
/// are produced by `App.install`; there is no separate asset step.
// Declared member by member, not a re-export of `build/assets/assets.zig`: that file's other `pub`
// declarations are for `build/app/install.zig` (Zig has no friend visibility). A line added here is
// a declaration supported downstream.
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
    // This build makes the tools, whose packages are lazy; configure runs again once they are fetched.
    if (is_root and !modules.fetchToolPackages(b)) return;
    const engine_modules = modules.createModules(b, target, optimize, is_root);
    const repository = engine_modules.repository orelse return;

    const test_step = addTests(b, engine_modules, repository);
    // The editor's own logic, needing no project (`editor/build.zig`).
    test_step.dependOn(editor_build.addTests(b));

    // The editor, for no project: it opens the one named on its command line, else the one opened
    // last, else its welcome.
    const editor = editor_build.add(b, repository.tools);
    // Every program of ours checked whole by `test`: the editor, `egg9` and the tools it carries, and the
    // project generator. Not `mr_glsl` and `spirv_cross`, dependencies' programs.
    addProgramCheck(b, test_step, editor.exe);
    for (editor.helpers) |helper| {
        const ours = !std.mem.eql(u8, helper.name, repository.tools.shader_compiler.name) and
            !std.mem.eql(u8, helper.name, repository.tools.shader_converter.name);
        if (ours) addProgramCheck(b, test_step, helper);
    }
    addProgramCheck(b, test_step, repository.project_init);
    const editor_install = editor.install();
    b.getInstallStep().dependOn(editor_install);
    const run_editor = b.addRunArtifact(editor.exe);
    run_editor.step.dependOn(editor_install);
    run_editor.addPassthruArgs();
    b.step("editor", "Run the editor: on the project given after --, else the one opened last").dependOn(&run_editor.step);

    addProjectSteps(b, repository.project_init, editor.installation_kind, editor_install);
    addSystemInstall(b, editor.installation_kind, editor_install);
    addDocs(b, engine_modules);
    // Root-only and opt-in: it writes committed sources (`build/internal/imgui.zig`).
    // Root-only and opt-in, as `imgui-bindings` below: it writes the engine's committed shaders
    // (`build/internal/shaders.zig`).
    b.step("engine-shaders", "Recompile the engine's own shaders into their committed SPIR-V and MSL, each mode's variant").dependOn(shaders.addInternalUpdate(b, .{
        .compiler = repository.tools.shader_compiler.getEmittedBin(),
        .converter = repository.tools.shader_converter.getEmittedBin(),
    }));
    const imgui_bindings = b.step("imgui-bindings", "Regenerate Dear ImGui's C wrapper and its description from the pinned ImGui (needs python3 with ply 3.11)");
    if (imgui_build.addBindingsUpdate(b)) |update| imgui_bindings.dependOn(update);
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

/// `program` compiled as itself — its `main` and everything that reaches — with no code generated and
/// nothing linked, by `step`. A test binary analyzes only what its tests call, so a program's own paths
/// — the editor's `Application`, a tool's command handling — would otherwise first fail to compile in
/// `install`: a rename can pass every test and leave the editor unbuildable. A twin of the program's
/// compile step that nothing asks a binary of is built with `-fno-emit-bin`.
fn addProgramCheck(b: *std.Build, step: *std.Build.Step, program: *std.Build.Step.Compile) void {
    const check = b.addExecutable(.{ .name = program.name, .root_module = program.root_module });
    step.dependOn(&check.step);
}

/// `new-project`, the generator as typed, and `test-project`, a generated project built against this
/// checkout by the editor's command line, installed by `editor_install` as `editor_kind` says.
/// Root-only: a project's own build has no use for either.
/// `system-install`: the portable editor built in `zig-out` installed on the system, by the `egg9` it
/// carries (`editor/src/system_install.zig`), which swaps it into `-Dapp-dir` in one step and records
/// the commit it is. It compiles nothing of its own: it installs what `install` built. Opt-in, and
/// only by name: it writes outside the build's own directories. Refused for a default install, which
/// is a bare executable built against this checkout, and for a checkout with changes not committed
/// unless `-Dallow-dirty`, so what is installed is a commit.
fn addSystemInstall(b: *std.Build, editor_kind: App.InstallationKind, editor_install: *std.Build.Step) void {
    const app_dir = b.option([]const u8, "app-dir", "Where system-install puts the editor's app (default /Applications)") orelse "/Applications";
    const allow_dirty = b.option(bool, "allow-dirty", "Let system-install install a checkout with changes not committed") orelse false;
    const step = b.step("system-install", "Install the portable editor built in zig-out into /Applications (or -Dapp-dir); needs -Deditor-kind=portable");
    if (editor_kind != .portable) {
        step.dependOn(&b.addFail("system-install installs the portable editor's app: pass -Deditor-kind=portable").step);
        return;
    }
    const egg9: std.Build.LazyPath = .{ .relative = .{ .base = .install_prefix, .sub_path = editor_build.name ++ ".app/Contents/MacOS/" ++ editor_build.cli_name } };
    const run = std.Build.Step.Run.create(b, "egg9 system-install");
    run.addFileArg(egg9);
    run.addArgs(&.{ "system-install", "--checkout", b.root.joinString(b.allocator, "") catch @panic("OOM"), "--to", app_dir });
    if (allow_dirty) run.addArg("--allow-dirty");
    // Every run: what is installed, and the checkout's state, are not inputs the cache can see.
    run.has_side_effects = true;
    run.step.dependOn(editor_install);
    step.dependOn(&run.step);
}

fn addProjectSteps(b: *std.Build, project_init: *std.Build.Step.Compile, editor_kind: App.InstallationKind, editor_install: *std.Build.Step) void {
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
    // export and its game as a library, by the editor's tools through `egg9` — on this checkout by
    // path. What being a dependency of a real project means, checked end to end; never part of `test`,
    // since it builds two apps.
    const test_project = b.step("test-project", "Generate a project and build it and the examples — game, export, game library — with the editor's tools, against this checkout");
    // `egg9` finds the tools beside itself, so it runs installed: where a default install puts it.
    if (editor_kind != .default) {
        test_project.dependOn(&b.addFail("test-project runs the editor's egg9 from a default install: leave -Deditor-kind at its default").step);
        return;
    }
    const egg9: std.Build.LazyPath = .{ .relative = .{ .base = .install_bin, .sub_path = b.fmt("egg9{s}", .{b.graph.host.result.exeFileExt()}) } };
    const generate = b.addRunArtifact(project_init);
    const project_root = generate.addOutputDirectoryArg("project");
    generate.addArgs(&.{ "--name=TestProject", "--bundle-identifier=dev.egg9.test-project" });
    generate.addArg(engine_flag);
    // The generated project lands in a directory of its own each time the generator changes; its build
    // keeps one cache for every run, inside this build's, so a new directory does not start cold and
    // leave a cache behind it, and deleting `.zig-cache` deletes it too.
    const project_cache = b.root.joinString(b.allocator, ".zig-cache/test-project") catch @panic("OOM");
    test_project.dependOn(buildWithEgg9(b, egg9, editor_install, project_root, project_cache));

    // Without the editor's tools, the project's build refuses, saying where they come from.
    const refused = b.addSystemCommand(&.{ b.graph.zig_exe, "build", "install" });
    refused.setCwd(project_root);
    refused.has_side_effects = true;
    refused.expectExitCode(1);
    refused.expectStdErrMatch("egg-9's build tools come from its editor");
    test_project.dependOn(&refused.step);

    // The examples, built the same way: a project of their own at `examples_commit`, cloned into the
    // cache once per commit, naming egg-9 by URL — which `egg9` builds against this checkout (`--fork`).
    const clone = b.addSystemCommand(&.{ "git", "-c", "advice.detachedHead=false", "clone", "--quiet", "--depth=1", "--revision=" ++ examples_commit, examples_url });
    const examples = clone.addOutputDirectoryArg("examples");
    const examples_cache = b.root.joinString(b.allocator, ".zig-cache/test-project-examples") catch @panic("OOM");
    test_project.dependOn(buildWithEgg9(b, egg9, editor_install, examples, examples_cache));
}

/// The examples, a project of their own, and the commit of them `test-project` builds: moved when a
/// change here needs one there.
const examples_url = "https://github.com/frandberg/egg9-examples";
const examples_commit = "1e44c1daeed19a01aff95cb25cf917351ed0f833";

/// The project in `directory` built through the editor's installed `egg9` — its game, its export and its
/// game as a library, into a prefix of its own — with its cache in `cache_dir`, or its own `.zig-cache`.
fn buildWithEgg9(b: *std.Build, egg9: std.Build.LazyPath, editor_install: *std.Build.Step, directory: std.Build.LazyPath, cache_dir: ?[]const u8) *std.Build.Step {
    const build_project = std.Build.Step.Run.create(b, "egg9 build");
    build_project.addFileArg(egg9);
    build_project.addArgs(&.{ "build", ".", "install", "export", "game-library", "--prefix" });
    _ = build_project.addOutputDirectoryArg("zig-out");
    if (cache_dir) |dir| build_project.addArgs(&.{ "--cache-dir", dir });
    // In the project, so the prefix is written relative to where its build runs.
    build_project.setCwd(directory);
    build_project.step.dependOn(editor_install);
    // Its inputs are the engine's sources, which this step cannot list: always run, and let the
    // project's own build decide what is out of date.
    build_project.has_side_effects = true;
    return &build_project.step;
}

/// `test`, `test-gpu`, `test-golden`, `test-audio` and `bench-physics`. `test` runs the modules that
/// have tests, so it stays buildable while the rest of the tree is not; a module gets a line here when
/// it gains tests.
///
/// Each `addTest` root is a *module*, and a module's tests are not collected by a root that merely
/// imports it — which is why `registry_ops` needs its own line below even though `asset_registry` imports
/// it. Miss that and the step builds, reports success and runs nothing.
fn addTests(b: *std.Build, engine_modules: modules.Modules, repository: modules.Repository) *std.Build.Step {
    const roots = repository.tests;
    const test_step = b.step("test", "Run every test that needs no device: asset formats, the registry tool and its ops, the baker, the project generator, maths and utils, core, the mixer, the app contract, the engine, the asset manager, the asset pipeline on its fixtures, the engine's committed shaders, the ImGui integration and the editor");
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.asset })).step);
    // `utils`: the bounded containers, the slot map, uuids, steps, the log ring and the PNG writer.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.utils })).step);
    // `core` for what in it is logic rather than interface: the atlas's pixels-to-texcoords conversion
    // (where its rotation and trim conventions live), texel and mip chain sizes, and the input fold.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.core })).step);
    // `engine` for everything in it that needs no device: the sprite pass's draw order and culling,
    // the cameras, physics, tilemaps, entities and scenes — a renderer itself needs a GPU to construct.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.engine })).step);
    // `asset_registry` for its logic: the `add` flags generated from `MetaData`'s own fields, and the
    // generated asset names. Its root module is already host-targeted, which is what `addTest` needs.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = repository.tools.asset_registry.root_module })).step);
    // `registry_ops` separately: a module's tests are not collected by a root that imports it, so
    // `asset_registry`'s step above does not reach the shared registry operations.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = repository.host_registry_ops })).step);
    // `asset_baker` for its packer and its GPOS kerning reader. Host-targeted like the registry tool,
    // and linking the C shim it bakes through; the bake itself is checked end to end by the pipeline's
    // fixture font below.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = repository.tools.asset_baker.root_module })).step);
    // The project generator: names, the fingerprint, substitution, and a new project's files parsed.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = repository.project_init.root_module })).step);
    // `math` for `Vector`/`Matrix`/`Transform`. Its own root, since `engine` merely imports it (the
    // trap above), and it needs the `test {}` block in `math/root.zig` too: a step alone collects zero.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.math })).step);
    // `gpu_parts`: the destruction queue, the global tables' allocator and the interface's rules, which
    // every backend is built from and none needs a device to test.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.gpu_parts })).step);
    // The mixer, rendered headless: what reaches the output is its `render`, called here as the audio
    // thread calls it.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.mixer })).step);
    // Cocoa, on macOS: a key's code, the modifiers and which characters are text, which need no window.
    if (engine_modules.cocoa) |cocoa| test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = cocoa })).step);
    // The audio output, on macOS: compiled here, so a binding that moves fails `test`, and run by
    // `test-audio` below, since its tests start the real default output.
    const audio_tests: ?*std.Build.Step.Compile = if (engine_modules.coreaudio) |coreaudio| b.addTest(.{ .root_module = coreaudio }) else null;
    if (audio_tests) |compile| test_step.dependOn(&compile.step);
    // `application`: `Hosted` and `check`, events mapped to canvases, steps in hertz, a game behind its
    // library api and its state layout, and each platform's settings directory.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.application })).step);
    // The asset manager, headless: everything that does not upload works without a GPU, so this needs
    // no device and belongs in `test` rather than beside the device steps below.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = roots.runtime })).step);
    // The ImGui integration's device-free parts: key and cursor mapping, clip-rect conversion, texture
    // ids, inspector type recognition. Links Dear ImGui, built from source.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.imgui })).step);
    // The asset pipeline end to end, on fixtures of its own (`tests/assets/`).
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = roots.asset_pipeline })).step);
    // The engine's `AssetSet` and scene format against the runtime's real asset manager: tests that
    // cross modules, under `tests/` (root `CLAUDE.md`, Testing).
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = roots.asset_set })).step);
    // The engine's audio sources in a real mixer with no output, their sounds through the real asset
    // manager: the engine, the manager and the mixer at once.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = roots.audio_sources })).step);
    // The engine's committed shaders against their sources, as `zig fmt --check` below holds the
    // sources to their form (`zig build engine-shaders` rewrites them).
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = roots.committed_shaders })).step);
    // `utils.png`'s images read back by a decoder, which `utils` itself cannot see.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = roots.png })).step);
    // Every source egg-9 owns is in `zig fmt`'s form.
    test_step.dependOn(&b.addFmt(.{
        .paths = &.{ b.path("build.zig"), b.path("build"), b.path("src"), b.path("editor"), b.path("tests"), b.path("bench") },
        .check = true,
    }).step);

    // The two device-backed steps. **Never dependencies of `test`**: they need a Metal device, and a
    // machine without one must still get a green `zig build test`. Without a device they skip with a
    // printed reason rather than fail — see `src/metal/tests/harness.zig`.
    const gpu_step = b.step("test-gpu", "Run the GPU backend's tests, the live worlds and the runtime's headless canvas against a real headless Metal device");
    // Not folded into `test-gpu`: the golden tests are roots of their own (the engine sits above
    // the backends, which cannot import it), and they read and write reference images on disk.
    const golden_step = b.step("test-golden", "Render fixed scenes headlessly on the GPU backend and compare them against tests/rendering/references/ (EGG9_UPDATE_GOLDEN=1 rewrites them)");
    for (roots.gpu) |device_roots| {
        // The backend's own tests, then the engine's live worlds, which draw through a renderer: the
        // engine on a device — and the runtime's headless canvas, drawn into and captured. Always run:
        // the device and its driver are inputs the cache cannot see.
        for ([_]*std.Build.Module{ device_roots.backend, device_roots.world, device_roots.world3d, device_roots.runtime }) |root| {
            const run = b.addRunArtifact(b.addTest(.{ .root_module = root }));
            run.has_side_effects = true;
            gpu_step.dependOn(&run.step);
        }
        for ([_]*std.Build.Module{ device_roots.golden_2d, device_roots.golden_imgui, device_roots.golden_3d }) |root| {
            const run = b.addRunArtifact(b.addTest(.{ .root_module = root }));
            // The references are read relative to the working directory, so pin it to the repo root
            // rather than wherever `zig build` happened to be invoked from.
            run.setCwd(b.path("."));
            // A rewrite or a failure must actually re-render: a cached "passed" against references that
            // have since changed on disk proves nothing.
            run.has_side_effects = true;
            golden_step.dependOn(&run.step);
        }
    }

    // The audio output on this machine's default output device. **Its run is never a dependency of
    // `test`**, which must stay green on a machine with no output — without one its tests skip with a
    // printed reason. Always run: the device is an input the cache cannot see.
    const audio_step = b.step("test-audio", "Run the audio output's tests against this machine's real default output, rendering silence");
    if (audio_tests) |compile| {
        const run = b.addRunArtifact(compile);
        run.has_side_effects = true;
        audio_step.dependOn(&run.step);
    }

    // Benchmarks: run on demand, never part of `test`. Timed code is the engine module as configured,
    // so run with `--release=fast`; the benchmark refuses to run otherwise.
    const bench_physics = b.addExecutable(.{ .name = "bench-physics", .root_module = roots.bench_physics });
    addProgramCheck(b, test_step, bench_physics);
    const bench_physics_step = b.step("bench-physics", "Time 2D and 3D physics: detection on still and moving simulations, a step at 1, 4 and 8 sub-steps, rays and shape casts (use --release=fast)");
    bench_physics_step.dependOn(&b.addRunArtifact(bench_physics).step);
    const bench_render_step = b.step("bench-render", "Time the 3D renderer on a heavy scene: each pass on the GPU and render on the CPU, at 0 to 1024 point lights (use --release=fast; Metal)");
    if (roots.bench_render3d) |root| {
        const bench_render = b.addExecutable(.{ .name = "bench-render", .root_module = root });
        addProgramCheck(b, test_step, bench_render);
        const run = b.addRunArtifact(bench_render);
        // Its artifact root is written under `.zig-cache`, beside this build's.
        run.setCwd(b.path("."));
        bench_render_step.dependOn(&run.step);
    }

    return test_step;
}

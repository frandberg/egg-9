//! The engine's module graph: its modules, its build tools and this repository's test roots.

const std = @import("std");
const shaders = @import("shaders.zig");
const imgui_build = @import("imgui.zig");
const file_dialog_build = @import("file_dialog.zig");
const spirv_cross_build = @import("spirv_cross.zig");
const asset_pipeline = @import("../assets/assets.zig");

/// The mode every tool the build runs is built in, whatever the app's: the shader compiler, the registry
/// tool, the baker, the project generator, the fingerprint and ImGui's bindings
/// generator, with the modules and libraries only they import (`build/CLAUDE.md`, hazards).
pub const tool_optimize: std.builtin.OptimizeMode = .ReleaseSafe;

/// The engine's build products: the modules an app links against, and — in this repository's own
/// build — the build tools, the project generator, the modules only a test step reads, and the test
/// and benchmark roots.
///
/// Only what has a reader — a module is added here when something needs it. `runtime` is absent:
/// `App.create` resolves it by name, the same way a consumer would.
pub const Modules = struct {
    engine: *std.Build.Module,
    /// The runtime↔program contract (`src/application/`): what an app declares and what the runtime
    /// hands it. The runtime imports it, and so does every program the runtime runs.
    application: *std.Build.Module,
    asset: *std.Build.Module,
    utils: *std.Build.Module,
    core: *std.Build.Module,
    /// Exported only so `build.zig` can give it a test step: `engine` merely imports it, and a
    /// module's tests are not collected by a root that merely imports it.
    math: *std.Build.Module,
    /// Exported for its test step, as `math` is: the backends merely import it.
    gpu_parts: *std.Build.Module,
    /// `core.Audio`'s one implementation (`src/mixer/`), exported for its test step, as `math` is.
    mixer: *std.Build.Module,
    /// The Cocoa window system, on a macOS target, exported for its test step: what needs no window.
    cocoa: ?*std.Build.Module,
    /// The audio output (`src/coreaudio/`), on a macOS target, exported for its test steps: compiled by
    /// `test`, run on the real default output by `test-audio`.
    coreaudio: ?*std.Build.Module,
    /// Dear ImGui on the engine — `src/imgui/`, with ImGui built by `imgui.zig`. What the editor builds its
    /// UI on; any app can import it.
    imgui: *std.Build.Module,
    /// What only this repository's own build makes, `null` when egg-9 is a dependency. A project
    /// depending on egg-9 configures the engine and nothing else: it runs its editor's tools, never
    /// builds its own, and the test roots read fixtures (`tests/assets/registry.json`) a fetched package
    /// does not carry.
    repository: ?Repository,
};

/// The root build's own products (`Modules.repository`).
pub const Repository = struct {
    /// The build tools, built for the host: what this build runs, and what the editor carries when it
    /// is built for the host.
    tools: Tools,
    /// The project generator (`src/tools/project_init/`): a new project's directory, run by
    /// `zig build new-project` and the editor's New project.
    project_init: *std.Build.Step.Compile,
    /// The registry operations `asset_registry` writes through, built for the host as the tool is.
    /// Exported only so `build.zig` can give it a test step: a module's tests are not collected by a
    /// root that merely imports it, so `asset_registry`'s step does not cover this one.
    host_registry_ops: *std.Build.Module,
    /// The test and benchmark roots.
    tests: TestRoots,
};

/// The roots `build.zig`'s test and benchmark steps run, built here because they need the graph's
/// private imports.
pub const TestRoots = struct {
    /// `src/runtime/` under its own module instance, rooted at `tests.zig`, so its headless tests can
    /// run: the real `runtime` module is a per-app template that needs `install_options` and an `app`,
    /// neither of which a test has. Covers what works without a GPU or a window: the asset manager's
    /// scenes, tilemaps, prefabs, manifest and reloads, mip levels and the byte conversion.
    runtime: *std.Build.Module,
    /// `tests/assets/pipeline.zig`: the asset pipeline end to end on fixtures of its own
    /// (`tests/assets/`) — the real `createArtifacts` and `createManifest` over a registry that is no
    /// app's, handed to the test as the `fixtures` options.
    asset_pipeline: *std.Build.Module,
    /// `tests/assets/asset_set.zig`: the engine's `AssetSet` and scene format against the runtime's
    /// real asset manager — tests that cross modules, so neither module's own test root holds them.
    asset_set: *std.Build.Module,
    /// `tests/audio/sources.zig`: the engine's audio sources played in a real mixer, their sounds loaded
    /// through the runtime's real asset manager — the engine, the manager and the mixer at once.
    audio_sources: *std.Build.Module,
    /// `tests/shaders/committed.zig`: each of the engine's committed shaders against its source compiled
    /// here (`shaders.Internal`).
    committed_shaders: *std.Build.Module,
    /// `tests/png/png.zig`: `utils.png`'s images read back by a decoder, which `utils` cannot see.
    png: *std.Build.Module,
    /// `bench/physics.zig`, the physics benchmark's root.
    bench_physics: *std.Build.Module,
    /// `bench/render3d.zig`, the 3D renderer's benchmark's root, on Metal: `null` until darwin-zig is
    /// fetched, which configuring again follows.
    bench_render3d: ?*std.Build.Module,
    /// The device-backed test steps' roots, once per GPU backend the target has: Metal's.
    gpu: []const DeviceRoots,
};

/// One GPU backend's device-backed roots. None links a window system: a backend names none (the
/// `*_integration` modules do), so a headless device test has nothing to link. Every file but the
/// backend's own imports it as `gpu_backend`, so one file runs on each backend.
pub const DeviceRoots = struct {
    /// The backend's name, as `install_options.gpu` spells it.
    name: []const u8,
    /// The backend module itself — `metal_api` — and its own device tests.
    backend: *std.Build.Module,
    /// `tests/rendering/renderer2d.zig`: the 2D renderer against a real device, read back to pixels.
    golden_2d: *std.Build.Module,
    /// `tests/rendering/imgui.zig`: the ImGui renderer the same way.
    golden_imgui: *std.Build.Module,
    /// `tests/rendering/renderer3d.zig`: the 3D renderer the same way, on meshes loaded by the real
    /// asset manager.
    golden_3d: *std.Build.Module,
    /// `tests/world/world2d.zig`: the engine's live world, which draws through a renderer and so
    /// needs a device.
    world: *std.Build.Module,
    /// `tests/world/world3d.zig`: the engine's live 3D world, the same way.
    world3d: *std.Build.Module,
    /// `src/runtime/device_tests.zig`: what the runtime provides that only a device shows — a headless
    /// canvas's offscreen target, drawn into and captured.
    runtime: *std.Build.Module,
};

/// The build tools a build runs and the editor carries, each built for one target in `tool_optimize`.
pub const Tools = struct {
    /// The one GLSL compiler, `mr_glsl`: registry shaders, and the engine's own where they are committed
    /// and checked (`shaders.Internal`).
    shader_compiler: *std.Build.Step.Compile,
    /// The one converter from SPIR-V to the Metal Shading Language, SPIRV-Cross's command line: the
    /// engine's committed shaders and registry shaders alike (`shaders.convertShader`).
    shader_converter: *std.Build.Step.Compile,
    /// Everything that touches `registry.json`, plus the two generators that need an asset's uuid.
    asset_registry: *std.Build.Step.Compile,
    /// The baker: a source into an artifact of another shape, run per entry (`build/assets/assets.zig`).
    asset_baker: *std.Build.Step.Compile,
    /// The fingerprint tool, which hashes what builds a binary (`fingerprint.zig`).
    fingerprint: *std.Build.Step.Compile,
    /// darwin-zig's extractor and generator, carried so that a project's build generates the
    /// platform's bindings without compiling them (`createPlatform`).
    darwin_extractor: *std.Build.Step.Compile,
    darwin_generator: *std.Build.Step.Compile,
};

/// darwin-zig's two tools for `target`, from an instance of it that builds only them.
fn createDarwinTools(b: *std.Build, target: std.Build.ResolvedTarget) struct { *std.Build.Step.Compile, *std.Build.Step.Compile } {
    const darwin_zig = b.lazyDependency("darwin_zig", .{
        .@"tool-target" = target.result.zigTriple(b.allocator) catch @panic("OOM"),
    }) orelse unreachable; // fetched by `fetchToolPackages`
    return .{ darwin_zig.artifact("apple-api"), darwin_zig.artifact("darwin-zig-generator") };
}

/// The build tools built for `target`: what the editor carries when it is built for a target other
/// than the host, whose tools `createModules` already makes. `b` is egg-9's own builder, its tool
/// packages fetched (`fetchToolPackages`).
pub fn createTools(b: *std.Build, target: std.Build.ResolvedTarget) Tools {
    const tool_modules = createToolModules(b, target);
    const darwin_extractor, const darwin_generator = createDarwinTools(b, target);
    return .{
        .shader_compiler = createShaderCompiler(b, target),
        .shader_converter = spirv_cross_build.createConverter(b, target, tool_optimize),
        .asset_registry = createAssetRegistry(b, tool_modules).tool,
        .asset_baker = createAssetBaker(b, tool_modules),
        .fingerprint = createFingerprint(b, target),
        .darwin_extractor = darwin_extractor,
        .darwin_generator = darwin_generator,
    };
}

/// Whether the packages only the build tools use are fetched, asking for them if not. Lazy, so a
/// project depending on egg-9 — which builds no tools — never fetches glslang; the root build asks
/// first, and configure runs again once they are.
pub fn fetchToolPackages(b: *std.Build) bool {
    const shader_compiler = b.lazyDependency("mr_glsl", .{ .target = b.graph.host, .optimize = tool_optimize });
    const shader_converter = b.lazyDependency("spirv_cross", .{});
    const clap = b.lazyDependency("clap", .{ .target = b.graph.host, .optimize = tool_optimize });
    const zigimg = b.lazyDependency("zigimg", .{ .target = b.graph.host, .optimize = tool_optimize });
    const darwin_zig = b.lazyDependency("darwin_zig", .{ .@"tool-target" = b.graph.host.result.zigTriple(b.allocator) catch @panic("OOM") });
    const bc7enc = b.lazyDependency("bc7enc_rdo", .{});
    return shader_compiler != null and shader_converter != null and clap != null and zigimg != null and darwin_zig != null and bc7enc != null;
}

/// The engine's modules, and — `is_root`, this repository's own build, its tool packages fetched
/// (`fetchToolPackages`) — its tools, generator and test and benchmark roots.
pub fn createModules(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, is_root: bool) Modules {
    // Metal on Cocoa alone: a build for another target is refused before anything is configured.
    if (target.result.os.tag != .macos) std.process.fatal("egg-9 builds for macOS, not {t}: Windows and Linux, on Vulkan and GLFW, are the vulkan-glfw branch's", .{target.result.os.tag});
    const math = b.addModule("math", .{
        .root_source_file = b.path("src/math/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const math_import = std.Build.Module.Import{ .name = "math", .module = math };

    const utils = b.addModule("utils", .{
        .root_source_file = b.path("src/utils/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const utils_import = std.Build.Module.Import{ .name = "utils", .module = utils };

    const config = b.addModule("config", .{
        .root_source_file = b.path("src/config/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const config_import = std.Build.Module.Import{ .name = "config", .module = config };

    // `utils` for the uuid generic, which means this module is *not* relative-importable from a
    // build script — build.zig's own compilation can resolve nothing but `std`. The build graph
    // imports `src/assets/format/` instead, which stays pure `std` for exactly that reason, and
    // reaches `Registry`/`Manifest` through `asset_registry` below.
    const assets = b.addModule("asset", .{
        .root_source_file = b.path("src/assets/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{utils_import},
    });
    const asset_import = std.Build.Module.Import{ .name = "asset", .module = assets };
    // The registry operations for the app's target, on the public `asset`, for an app that registers
    // what it makes — the editor, which resolves it by name through the engine's builder as it reaches
    // the rest. The host instance in `createAssetRegistry` is the tool's: handing a compilation a module
    // of another target miscompiles quietly (`ToolModules`).
    _ = b.addModule("registry_ops", .{
        .root_source_file = b.path("src/tools/asset_registry/ops.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ asset_import, utils_import },
    });

    // `core` needs `asset` only for the handle types on the `Assets` interface.
    const core = b.addModule("core", .{
        .root_source_file = b.path("src/core/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ math_import, utils_import, config_import, asset_import },
    });
    const core_import = std.Build.Module.Import{ .name = "core", .module = core };

    // The contract between the runtime and the program it runs. Not part of `core`, which is the
    // vocabulary engine code and apps program against: the engine never names this, an app does.
    const application = b.addModule("application", .{
        .root_source_file = b.path("src/application/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ core_import, config_import, asset_import, math_import, utils_import },
    });
    const application_import = std.Build.Module.Import{ .name = "application", .module = application };

    const engine = b.addModule("egg-9", .{
        .root_source_file = b.path("src/engine/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ asset_import, core_import, math_import, utils_import },
    });
    // A fixture beside the tests that read it, covering all four frame shapes: plain, trimmed,
    // rotated, and rotated-and-trimmed — the rotation and trim conventions this engine picks rather
    // than reads. Not the platformer's atlas, which has nothing rotated or trimmed. Only the layout is
    // needed: the tests parse it and synthesize a page handle, never loading pixels, so there is no
    // PNG beside it and no registry entry.
    core.addAnonymousImport("atlas_test_layout", .{
        .root_source_file = b.path("src/core/assets/frame_shapes_test_atlas.json"),
    });

    // Attached here, not by the caller: `egg-9` does not compile without them, so handing it out
    // before they exist would hand out a broken module.
    shaders.embedInternal(b, engine, .engine, optimize);
    const engine_import = std.Build.Module.Import{ .name = "egg-9", .module = engine };

    // What every GPU backend is built from, on `core`'s vocabulary, imported by each backend alike.
    const gpu_parts = b.addModule("gpu_parts", .{
        .root_source_file = b.path("src/gpu_parts/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ core_import, math_import, utils_import },
    });

    // `core.Audio` in portable Zig: the mixer, rendered by whatever output calls it.
    const mixer = b.addModule("mixer", .{
        .root_source_file = b.path("src/mixer/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ core_import, math_import, utils_import, config_import },
    });

    // The Metal backend, Cocoa, where they meet and the audio output, each registered by name for
    // what this build makes from them; a project's build makes its own (`createPlatform`).
    const platform = createPlatform(b, target, optimize, null);
    if (platform) |modules| for (modules.imports()) |import| {
        b.modules.put(b.graph.arena, b.graph.dupeString(import.name), import.module) catch @panic("OOM");
    };
    const metal_api: ?*std.Build.Module = if (platform) |modules| modules.metal_api else null;
    const cocoa_api: ?*std.Build.Module = if (platform) |modules| modules.cocoa_api else null;
    const coreaudio_api: ?*std.Build.Module = if (platform) |modules| modules.coreaudio_api else null;

    // `asset` for the manifest/handle types and the baked formats it reads, and the `mixer` it plays an
    // app's audio through. No window system, GPU backend or audio output: `App.create` adds the ones
    // the app is built on.
    //
    // A *template*, not a module anything is built from: `App.create` resolves it by name through
    // `engine_builder.modules.get("runtime")` — the path a downstream consumer has too — and clones
    // it per app, so binding `"app"` cannot leak between two apps in one graph.
    _ = b.addModule("runtime", .{
        .root_source_file = b.path("src/runtime/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ core_import, math_import, utils_import, asset_import, application_import, config_import, .{ .name = "mixer", .module = mixer } },
    });

    const imgui = createImgui(b, target, optimize, engine_import, core_import, math_import, utils_import);
    // Imported by name, by the editor (`editor/build.zig`).
    createFileDialog(b, target, optimize);

    const repository: ?Repository = if (!is_root) null else repository: {
        // Host-targeted, not `target`: the tools run *during* the build, so each has to be a binary the
        // build machine can execute. Building one for the app's target breaks every cross-compile.
        const host_modules = createToolModules(b, b.graph.host);
        const registry_tool = createAssetRegistry(b, host_modules);
        const darwin_extractor, const darwin_generator = createDarwinTools(b, b.graph.host);
        const tools: Tools = .{
            .shader_compiler = createShaderCompiler(b, b.graph.host),
            .shader_converter = spirv_cross_build.createConverter(b, b.graph.host, tool_optimize),
            .asset_registry = registry_tool.tool,
            .asset_baker = createAssetBaker(b, host_modules),
            .fingerprint = createFingerprint(b, b.graph.host),
            .darwin_extractor = darwin_extractor,
            .darwin_generator = darwin_generator,
        };

        // The image decoder, which the baker bakes textures with and the tests read and write their PNGs
        // with — a reference, a model's image. Nothing a program runs decodes an image.
        const zigimg_import = std.Build.Module.Import{ .name = "zigimg", .module = (b.lazyDependency("zigimg", .{ .target = target, .optimize = optimize }) orelse unreachable).module("zigimg") };

        const runtime_tests = b.createModule(.{
            .root_source_file = b.path("src/runtime/tests.zig"),
            .target = target,
            .optimize = optimize,
            // No `egg-9`: the runtime never names the engine, and neither do its tests. What crosses from
            // the engine into the manager is `asset_set_tests`, under `tests/`.
            .imports = &.{ core_import, asset_import, math_import, utils_import, config_import, application_import, .{ .name = "mixer", .module = mixer } },
        });

        // The asset manager alone, rooted at its own file, for a test outside `src/runtime/` to reach —
        // the runtime module itself is a per-app template no test can import.
        const asset_manager_tests_import = std.Build.Module.Import{ .name = "asset_manager", .module = b.createModule(.{
            .root_source_file = b.path("src/runtime/asset_manager/manager.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{ core_import, asset_import, math_import, config_import },
        }) };

        const audio_sources_tests = b.createModule(.{
            .root_source_file = b.path("tests/audio/sources.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{ engine_import, asset_manager_tests_import, config_import, .{ .name = "mixer", .module = mixer } },
        });

        // The pipeline's fixtures, built by the real pipeline — what an app's install does — and
        // handed to the test as paths.
        const fixture_registry = "tests/assets/registry.json";
        const fixture_artifacts = asset_pipeline.createArtifacts(b, tools.shader_compiler.getEmittedBin(), tools.shader_converter.getEmittedBin(), tools.asset_baker.getEmittedBin(), fixture_registry, optimize);
        const fixture_options = b.addOptions();
        fixture_options.addOptionPathDirectory("artifact_root", fixture_artifacts);
        // Where the fixtures' sources are, relative to the build root the test runs in: what a copied
        // artifact is compared with.
        fixture_options.addOption([]const u8, "source_root", std.fs.path.dirname(fixture_registry).?);
        fixture_options.addOptionPath("manifest", asset_pipeline.createManifest(b, tools.asset_registry.getEmittedBin(), fixture_registry, fixture_artifacts));
        // The golden test draws text in the fixtures' baked font, read from their artifacts as the
        // pipeline test reads them.
        const fixtures_module = fixture_options.createModule();
        // The engine's asset sets over the real manager, and the fixtures' baked sounds made in a real mixer.
        const asset_set_tests = b.createModule(.{
            .root_source_file = b.path("tests/assets/asset_set.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{ engine_import, asset_manager_tests_import, .{ .name = "fixtures", .module = fixtures_module }, .{ .name = "mixer", .module = mixer } },
        });
        const asset_pipeline_tests = b.createModule(.{
            .root_source_file = b.path("tests/assets/pipeline.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{ asset_import, zigimg_import, .{ .name = "fixtures", .module = fixture_options.createModule() } },
        });

        // Each of the engine's shaders made in each form as each variant, beside its committed file,
        // under `compiled_<i>` and `committed_<i>`, with the committed paths as `paths[i]`.
        const committed_shaders_tests = b.createModule(.{
            .root_source_file = b.path("tests/shaders/committed.zig"),
            .target = target,
            .optimize = optimize,
        });
        var committed_paths: std.ArrayList([]const u8) = .empty;
        const shader_tools: shaders.InternalTools = .{
            .compiler = tools.shader_compiler.getEmittedBin(),
            .converter = tools.shader_converter.getEmittedBin(),
        };
        for (shaders.internal) |shader| {
            for (std.enums.values(shaders.Form)) |form| for (std.enums.values(shaders.Variant)) |variant| {
                const index = committed_paths.items.len;
                const path = shader.committedPath(b, form, variant);
                committed_paths.append(b.allocator, path) catch @panic("OOM");
                committed_shaders_tests.addAnonymousImport(b.fmt("compiled_{d}", .{index}), .{ .root_source_file = shader.make(b, shader_tools, form, variant) });
                committed_shaders_tests.addAnonymousImport(b.fmt("committed_{d}", .{index}), .{ .root_source_file = b.path(path) });
            };
        }
        const committed_shaders_options = b.addOptions();
        committed_shaders_options.addOption([]const []const u8, "paths", committed_paths.items);
        committed_shaders_tests.addImport("shaders", committed_shaders_options.createModule());

        const png_tests = b.createModule(.{
            .root_source_file = b.path("tests/png/png.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{ utils_import, zigimg_import },
        });

        const bench_physics = b.createModule(.{
            .root_source_file = b.path("bench/physics.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{engine_import},
        });

        // The renderer on a real device, over the real asset manager, timed by its own passes' times —
        // which only Metal records yet.
        const bench_render3d: ?*std.Build.Module = if (metal_api) |metal| b.createModule(.{
            .root_source_file = b.path("bench/render3d.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{ engine_import, .{ .name = "gpu_backend", .module = metal }, asset_manager_tests_import, asset_import, config_import, .{ .name = "fixtures", .module = fixtures_module } },
        }) else null;

        // Each device-backed root once per backend, the backend imported as `gpu_backend`.
        const backends = [_]struct { []const u8, ?*std.Build.Module }{.{ "metal", metal_api }};
        var device_roots: std.ArrayList(DeviceRoots) = .empty;
        for (backends, 0..) |entry, index| {
            const name, const optional_backend = entry;
            const backend = optional_backend orelse continue;
            const backend_import = std.Build.Module.Import{ .name = "gpu_backend", .module = backend };
            // Which backend the golden tests run on (`tests/rendering/reference.zig`). The references
            // are one set for every backend, rewritten by the first alone, so two runs never write one
            // file.
            const golden_options = b.addOptions();
            golden_options.addOption([]const u8, "backend", name);
            golden_options.addOption(bool, "writes_references", index == 0);
            const golden_import = std.Build.Module.Import{ .name = "golden", .module = golden_options.createModule() };
            const fixtures_import = std.Build.Module.Import{ .name = "fixtures", .module = fixtures_module };
            device_roots.append(b.allocator, .{
                .name = name,
                .backend = backend,
                .golden_2d = b.createModule(.{
                    .root_source_file = b.path("tests/rendering/renderer2d.zig"),
                    .target = target,
                    .optimize = optimize,
                    .imports = &.{ engine_import, backend_import, asset_import, zigimg_import, golden_import, fixtures_import },
                }),
                .golden_imgui = b.createModule(.{
                    .root_source_file = b.path("tests/rendering/imgui.zig"),
                    .target = target,
                    .optimize = optimize,
                    .imports = &.{ engine_import, backend_import, zigimg_import, golden_import, .{ .name = "imgui_integration", .module = imgui } },
                }),
                // The 3D renderer over the real asset manager, its meshes made in code beside the
                // pipeline's clustered sphere, which only the baker makes.
                .golden_3d = b.createModule(.{
                    .root_source_file = b.path("tests/rendering/renderer3d.zig"),
                    .target = target,
                    .optimize = optimize,
                    .imports = &.{ engine_import, backend_import, asset_manager_tests_import, asset_import, zigimg_import, golden_import, fixtures_import },
                }),
                // The world on a device, over the real asset manager for a scene with prefabs, and over
                // the pipeline's fixtures on the device for what only a device loads — an atlas, a
                // texture, a font.
                .world = b.createModule(.{
                    .root_source_file = b.path("tests/world/world2d.zig"),
                    .target = target,
                    .optimize = optimize,
                    .imports = &.{ engine_import, backend_import, asset_manager_tests_import, asset_import, fixtures_import, .{ .name = "mixer", .module = mixer } },
                }),
                .world3d = b.createModule(.{
                    .root_source_file = b.path("tests/world/world3d.zig"),
                    .target = target,
                    .optimize = optimize,
                    .imports = &.{ engine_import, backend_import, asset_manager_tests_import, asset_import, fixtures_import, .{ .name = "mixer", .module = mixer } },
                }),
                // The runtime's own device tests, in a module instance of their own as its headless
                // tests are: no `egg-9`, which the runtime never names.
                .runtime = b.createModule(.{
                    .root_source_file = b.path("src/runtime/device_tests.zig"),
                    .target = target,
                    .optimize = optimize,
                    .imports = &.{ core_import, math_import, utils_import, application_import, backend_import },
                }),
            }) catch @panic("OOM");
        }
        const tests: TestRoots = .{
            .runtime = runtime_tests,
            .asset_pipeline = asset_pipeline_tests,
            .asset_set = asset_set_tests,
            .audio_sources = audio_sources_tests,
            .committed_shaders = committed_shaders_tests,
            .png = png_tests,
            .bench_physics = bench_physics,
            .bench_render3d = bench_render3d,
            .gpu = device_roots.items,
        };
        break :repository .{
            .tools = tools,
            .project_init = createProjectInit(b, host_modules),
            .host_registry_ops = registry_tool.ops,
            .tests = tests,
        };
    };

    return .{
        .engine = engine,
        .application = application,
        .imgui = imgui,
        .asset = assets,
        .utils = utils,
        .core = core,
        .math = math,
        .gpu_parts = gpu_parts,
        .mixer = mixer,
        .cocoa = cocoa_api,
        .coreaudio = coreaudio_api,
        .repository = repository,
    };
}

/// The platform's modules: the Metal backend, Cocoa, where the two meet and the audio output.
pub const Platform = struct {
    metal_api: *std.Build.Module,
    cocoa_api: *std.Build.Module,
    metal_cocoa_integration: *std.Build.Module,
    coreaudio_api: *std.Build.Module,

    /// Each by the name a program imports it by.
    pub fn imports(self: Platform) [4]std.Build.Module.Import {
        return .{
            .{ .name = "metal_api", .module = self.metal_api },
            .{ .name = "cocoa_api", .module = self.cocoa_api },
            .{ .name = "metal_cocoa_integration", .module = self.metal_cocoa_integration },
            .{ .name = "coreaudio_api", .module = self.coreaudio_api },
        };
    }
};

/// darwin-zig's tools, prebuilt: what a project's build is handed by the editor.
pub const DarwinTools = struct {
    extractor: std.Build.LazyPath,
    generator: std.Build.LazyPath,
};

/// The platform's modules for `target`, on darwin-zig's bindings generated from the SDK installed
/// where the build runs — by `tools` when given, else by the tools darwin-zig builds. `b` is egg-9's
/// builder, whose `core`, `math`, `utils`, `config` and `gpu_parts` they import, its `createModules`
/// run. `null` until darwin-zig is fetched, which the lazy dependency asks for, configure then
/// running again. Call it once per build: every module on the bindings shares one instance of them,
/// AppKit's included, since two would be two sets of types for one class.
pub fn createPlatform(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, tools: ?DarwinTools) ?Platform {
    const frameworks: []const []const u8 = &.{ "Foundation", "Metal", "QuartzCore", "AppKit", "CoreGraphics", "AudioToolbox", "CoreAudio", "CoreAudioTypes", "GameController", "CoreHaptics" };
    const clang_target = b.fmt("{s}-apple-macos15.0", .{if (target.result.cpu.arch == .aarch64) "arm64" else @tagName(target.result.cpu.arch)});
    const darwin_zig = if (tools) |given| b.lazyDependency("darwin_zig", .{
        .target = target,
        .optimize = optimize,
        .frameworks = frameworks,
        .@"clang-target" = clang_target,
        .extractor = given.extractor,
        .generator = given.generator,
    }) else b.lazyDependency("darwin_zig", .{
        .target = target,
        .optimize = optimize,
        .frameworks = frameworks,
        .@"clang-target" = clang_target,
    });
    const darwin = (darwin_zig orelse return null).module("darwin");
    const engine_module = struct {
        fn get(builder: *std.Build, name: []const u8) std.Build.Module.Import {
            return .{ .name = name, .module = builder.modules.get(name) orelse std.debug.panic("egg-9 has no module '{s}'", .{name}) };
        }
    }.get;
    const darwin_import: std.Build.Module.Import = .{ .name = "darwin", .module = darwin };
    const core, const math, const utils = .{ engine_module(b, "core"), engine_module(b, "math"), engine_module(b, "utils") };
    const metal_api = b.createModule(.{
        .root_source_file = b.path("src/metal/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ darwin_import, core, math, utils, engine_module(b, "config"), engine_module(b, "gpu_parts") },
    });
    // Cocoa, macOS's own window system, on darwin-zig's AppKit; and where it meets Metal — a layer on a
    // window's view and the display link that calls the program's frames.
    const cocoa_api = b.createModule(.{
        .root_source_file = b.path("src/cocoa/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ darwin_import, core, math, utils },
    });
    const metal_cocoa_integration = b.createModule(.{
        .root_source_file = b.path("src/metal_cocoa/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ darwin_import, .{ .name = "cocoa_api", .module = cocoa_api } },
    });
    // The audio output, on darwin-zig's AudioToolbox: the default output unit calling a render function.
    // It names no mixer, and the mixer names no output: the runtime wires the two.
    const coreaudio_api = b.createModule(.{
        .root_source_file = b.path("src/coreaudio/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{darwin_import},
    });
    return .{ .metal_api = metal_api, .cocoa_api = cocoa_api, .metal_cocoa_integration = metal_cocoa_integration, .coreaudio_api = coreaudio_api };
}

/// The registry tool (`src/tools/asset_registry/`): everything that touches `registry.json`, plus the
/// two generators that need an asset's uuid. Run as `zig build asset-reg -- …`.
///
/// `ops` is a module of its own (`src/tools/asset_registry/CLAUDE.md`), so it needs its own test
/// step: a module's tests are not collected by a root that merely imports it.
///
/// Built for `tools.target`, on the instances of `asset` and `clap` every tool for it shares.
fn createAssetRegistry(b: *std.Build, tools: ToolModules) struct {
    tool: *std.Build.Step.Compile,
    ops: *std.Build.Module,
} {
    const asset_import = std.Build.Module.Import{ .name = "asset", .module = tools.asset };

    const ops = b.createModule(.{
        .root_source_file = b.path("src/tools/asset_registry/ops.zig"),
        .target = tools.target,
        .optimize = tool_optimize,
        .imports = &.{ asset_import, .{ .name = "utils", .module = tools.utils } },
    });

    return .{
        .ops = ops,
        .tool = b.addExecutable(.{
            .name = asset_pipeline.artifact_names.asset_registry,
            .root_module = b.createModule(.{
                .root_source_file = b.path("src/tools/asset_registry/main.zig"),
                .target = tools.target,
                .optimize = tool_optimize,
                .imports = &.{
                    asset_import,
                    .{ .name = "registry_ops", .module = ops },
                    .{ .name = "clap", .module = tools.clap },
                },
            }),
        }),
    };
}

/// What the build tools import, built for one target (`target`): private instances of `asset`,
/// `utils`, `math`, `clap` and `zigimg`, made with `b.createModule` — never a second `b.addModule("asset", …)`,
/// which would overwrite the public entry a consumer resolves. Handing a tool a module of another
/// target miscompiles quietly on a cross-compile (`build/CLAUDE.md`, known hazards).
const ToolModules = struct {
    target: std.Build.ResolvedTarget,
    asset: *std.Build.Module,
    utils: *std.Build.Module,
    math: *std.Build.Module,
    clap: *std.Build.Module,
    zigimg: *std.Build.Module,
};

fn createToolModules(b: *std.Build, target: std.Build.ResolvedTarget) ToolModules {
    const utils = b.createModule(.{
        .root_source_file = b.path("src/utils/root.zig"),
        .target = target,
        .optimize = tool_optimize,
    });
    return .{
        .target = target,
        .asset = b.createModule(.{
            .root_source_file = b.path("src/assets/root.zig"),
            .target = target,
            .optimize = tool_optimize,
            .imports = &.{.{ .name = "utils", .module = utils }},
        }),
        .utils = utils,
        // The color curves a texture's mip levels are averaged through.
        .math = b.createModule(.{ .root_source_file = b.path("src/math/root.zig"), .target = target, .optimize = tool_optimize }),
        // Argument parsing. A tool dependency only — nothing at runtime uses it.
        .clap = (b.lazyDependency("clap", .{ .target = target, .optimize = tool_optimize }) orelse unreachable).module("clap"),
        // The baker decodes the images it bakes into textures.
        .zigimg = (b.lazyDependency("zigimg", .{ .target = target, .optimize = tool_optimize }) orelse unreachable).module("zigimg"),
    };
}

/// The GLSL compiler, `mr_glsl`, which builds glslang and SPIRV-Tools from source.
fn createShaderCompiler(b: *std.Build, target: std.Build.ResolvedTarget) *std.Build.Step.Compile {
    const dependency = b.lazyDependency("mr_glsl", .{ .target = target, .optimize = tool_optimize }) orelse unreachable;
    return dependency.artifact(asset_pipeline.artifact_names.shader_compiler);
}

/// The baker (`src/tools/asset_baker/`): a source into an artifact of another shape — a TrueType
/// face into a distance-field page and its layout, a glTF model into a mesh or a collision mesh, a WAV
/// or an Ogg Vorbis file into a sound. Built for `tools.target`
/// as the registry tool is, and apart from it because it links C, each a plain source package pinned
/// by commit and compiled with a shim the Zig side declares by hand: stb_truetype (public domain) with
/// `font/truetype_shim.c`, stb_vorbis (the same package) with `sound/vorbis_shim.c`, and cgltf (MIT)
/// and MikkTSpace (zlib) with `model/gltf_shim.c`; meshoptimizer (MIT), pinned by tag, whose plain C
/// interface `mesh/meshopt.zig` declares with no shim; and bc7enc and bc7decomp (MIT or public domain)
/// with `texture/bc7_shim.cpp`.
fn createAssetBaker(b: *std.Build, tools: ToolModules) *std.Build.Step.Compile {
    const stb = b.dependency("stb", .{});
    // A library of its own, as ImGuizmo is: C compiled into the tested module fails `--fuzz`'s link
    // (`build/CLAUDE.md`, hazards).
    const truetype = b.addLibrary(.{
        .name = "truetype",
        .root_module = b.createModule(.{ .target = tools.target, .optimize = tool_optimize, .link_libc = true }),
    });
    truetype.root_module.addIncludePath(stb.path(""));
    truetype.root_module.addCSourceFile(.{ .file = b.path("src/tools/asset_baker/font/truetype_shim.c") });
    const cgltf = b.dependency("cgltf", .{});
    const mikktspace = b.dependency("mikktspace", .{});
    const gltf = b.addLibrary(.{
        .name = "gltf",
        .root_module = b.createModule(.{ .target = tools.target, .optimize = tool_optimize, .link_libc = true }),
    });
    gltf.root_module.addIncludePath(cgltf.path(""));
    gltf.root_module.addIncludePath(mikktspace.path(""));
    gltf.root_module.addCSourceFile(.{ .file = patchSource(b, mikktspace, "mikktspace.c", &mikktspace_fixes) });
    gltf.root_module.addCSourceFile(.{ .file = b.path("src/tools/asset_baker/model/gltf_shim.c") });
    const vorbis = b.addLibrary(.{
        .name = "vorbis",
        .root_module = b.createModule(.{ .target = tools.target, .optimize = tool_optimize, .link_libc = true }),
    });
    // The shim includes stb_vorbis.c patched, from a directory of its own.
    vorbis.root_module.addIncludePath(patchSource(b, stb, "stb_vorbis.c", &stb_vorbis_fixes).dirname());
    vorbis.root_module.addCSourceFile(.{ .file = b.path("src/tools/asset_baker/sound/vorbis_shim.c") });
    const meshoptimizer = b.dependency("meshoptimizer", .{});
    const meshopt = b.addLibrary(.{
        .name = "meshopt",
        .root_module = b.createModule(.{ .target = tools.target, .optimize = tool_optimize, .link_libc = true, .link_libcpp = true }),
    });
    // Every source, as its own CMake build compiles them: what one function needs of another is the
    // library's to know.
    meshopt.root_module.addCSourceFiles(.{ .root = meshoptimizer.path("src"), .files = &meshoptimizer_sources, .flags = &.{ "-fno-exceptions", "-fno-rtti" } });
    // Its cluster level-of-detail builder, a header of its demo's, compiled once in a file of ours.
    meshopt.root_module.addIncludePath(meshoptimizer.path("src"));
    meshopt.root_module.addIncludePath(meshoptimizer.path("demo"));
    meshopt.root_module.addCSourceFile(.{ .file = b.path("src/tools/asset_baker/mesh/clusterlod.cpp"), .flags = &.{ "-fno-exceptions", "-fno-rtti" } });
    // Fetched with the tools' other packages (`fetchToolPackages`).
    const bc7enc_rdo = b.lazyDependency("bc7enc_rdo", .{}) orelse unreachable;
    const bc7 = b.addLibrary(.{
        .name = "bc7",
        .root_module = b.createModule(.{ .target = tools.target, .optimize = tool_optimize, .link_libc = true, .link_libcpp = true }),
    });
    bc7.root_module.addIncludePath(bc7enc_rdo.path(""));
    bc7.root_module.addCSourceFiles(.{ .root = bc7enc_rdo.path(""), .files = &.{ "bc7enc.cpp", "bc7decomp.cpp" }, .flags = &.{ "-fno-exceptions", "-fno-rtti" } });
    bc7.root_module.addCSourceFile(.{ .file = b.path("src/tools/asset_baker/texture/bc7_shim.cpp"), .flags = &.{ "-fno-exceptions", "-fno-rtti" } });
    const root_module = b.createModule(.{
        .root_source_file = b.path("src/tools/asset_baker/main.zig"),
        .target = tools.target,
        .optimize = tool_optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "asset", .module = tools.asset },
            .{ .name = "clap", .module = tools.clap },
            .{ .name = "math", .module = tools.math },
            .{ .name = "zigimg", .module = tools.zigimg },
        },
    });
    // A progressive JPEG for the image decoder's test: a fixture beside the pipeline's, embedded since
    // the baker's own directory cannot reach `tests/`.
    root_module.addAnonymousImport("progressive_jpeg_fixture", .{ .root_source_file = b.path("tests/assets/textures/progressive.jpg") });
    root_module.addAnonymousImport("vorbis_fixture", .{ .root_source_file = b.path("tests/assets/sounds/tone.ogg") });
    root_module.linkLibrary(truetype);
    root_module.linkLibrary(vorbis);
    root_module.linkLibrary(gltf);
    root_module.linkLibrary(meshopt);
    root_module.linkLibrary(bc7);
    return b.addExecutable(.{
        .name = asset_pipeline.artifact_names.asset_baker,
        .root_module = root_module,
    });
}

/// meshoptimizer's sources, as its `src/` holds them at the pinned tag.
const meshoptimizer_sources = [_][]const u8{
    "allocator.cpp",       "clusterizer.cpp",  "indexanalyzer.cpp",   "indexcodec.cpp",        "indexgenerator.cpp",
    "meshletcodec.cpp",    "meshletutils.cpp", "opacitymap.cpp",      "overdrawoptimizer.cpp", "partition.cpp",
    "quantization.cpp",    "rasterizer.cpp",   "remesher.cpp",        "simplifier.cpp",        "spatialorder.cpp",
    "stripifier.cpp",      "tangentspace.cpp", "vcacheoptimizer.cpp", "vertexcodec.cpp",       "vertexfilter.cpp",
    "vfetchoptimizer.cpp",
};

/// A fix to a pinned C source: `broken`, there `count` times, each made `fixed`.
const SourceFix = struct { broken: []const u8, fixed: []const u8, count: usize = 1 };

/// `file` of the pinned `dependency` with `fixes` made, in order, read from the package at configure
/// time. The build fails if a fix's `broken` is not there `count` times, so an upstream change is seen
/// rather than compiled unpatched.
fn patchSource(b: *std.Build, dependency: *std.Build.Dependency, file: []const u8, fixes: []const SourceFix) std.Build.LazyPath {
    const root = dependency.builder.root;
    const path = b.pathJoin(&.{ root.sub_path, file });
    var source = root.root_dir.handle.readFileAlloc(b.graph.io, path, b.allocator, .limited(1 << 20)) catch |err| {
        std.debug.panic("failed to read the pinned source '{s}': {t}", .{ path, err });
    };
    for (fixes) |fix| {
        const count = std.mem.count(u8, source, fix.broken);
        if (count != fix.count) std.debug.panic("'{s}' holds {d}, not {d}, of what patchSource fixes; look again:\n{s}", .{ path, count, fix.count, fix.broken });
        source = std.mem.replaceOwned(u8, b.allocator, source, fix.broken, fix.fixed) catch @panic("OOM");
    }
    return b.addWriteFiles().add(file, source);
}

/// MikkTSpace's one fix: its quicksorts rotate their seed by `seed >> (32 - t)`, a shift by 32 when `t`
/// is 0 — undefined in C, and a trap under the sanitizer on meshes whose seed reaches it (a cube does).
/// Masked to `(32 - t) & 31`, the shift x86 and arm64 make of it anyway.
const mikktspace_fixes = [_]SourceFix{
    .{ .broken = "t=(uSeed<<t)|(uSeed>>(32-t));", .fixed = "t=(uSeed<<t)|(uSeed>>((32-t)&31));", .count = 2 },
};

/// stb_vorbis's fixes: what a corrupt stream makes undefined in C — a trap under the sanitizer, or
/// memory read and written out of bounds — or reports as out of memory
/// (`src/tools/asset_baker/CLAUDE.md`, Sounds).
const stb_vorbis_fixes = [_]SourceFix{
    // A packet's bytes past its end read as -1, which a shift of the signed byte is undefined on.
    .{
        .broken =
        \\   x += get8_packet(f) << 8;
        \\   x += get8_packet(f) << 16;
        ,
        .fixed =
        \\   x += (uint32) get8_packet(f) << 8;
        \\   x += (uint32) get8_packet(f) << 16;
        ,
    },
    // The comment header's lengths, refused when negative or past the end of the stream — an
    // allocation of none, a size that overflows or one larger than the file — and the last comment
    // when it runs past the end of its packet: whatever follows another is read as -1.
    .{
        .broken =
        \\   len = get32_packet(f);
        \\   f->vendor = (char*)setup_malloc(f, sizeof(char) * (len+1));
        ,
        .fixed =
        \\   len = get32_packet(f);
        \\   if (len < 0 || len > f->stream_end - f->stream) return error(f, VORBIS_invalid_setup);
        \\   f->vendor = (char*)setup_malloc(f, sizeof(char) * (len+1));
        ,
    },
    .{
        .broken =
        \\   f->comment_list_length = get32_packet(f);
        ,
        .fixed =
        \\   f->comment_list_length = get32_packet(f);
        \\   if (f->comment_list_length < 0 || f->comment_list_length > (f->stream_end - f->stream) / 4) return error(f, VORBIS_invalid_setup);
        ,
    },
    // Zeroed, so a header refused partway frees only the comments it read.
    .{
        .broken =
        \\      if (f->comment_list == NULL)                  return error(f, VORBIS_outofmem);
        ,
        .fixed =
        \\      if (f->comment_list == NULL)                  return error(f, VORBIS_outofmem);
        \\      memset(f->comment_list, 0, sizeof(char*) * (f->comment_list_length));
        ,
    },
    .{
        .broken =
        \\      len = get32_packet(f);
        \\      f->comment_list[i] = (char*)setup_malloc(f, sizeof(char) * (len+1));
        ,
        .fixed =
        \\      len = get32_packet(f);
        \\      if (len < 0 || len > f->stream_end - f->stream) return error(f, VORBIS_invalid_setup);
        \\      f->comment_list[i] = (char*)setup_malloc(f, sizeof(char) * (len+1));
        ,
    },
    .{
        .broken =
        \\         f->comment_list[i][j] = get8_packet(f);
        ,
        .fixed =
        \\         int c = get8_packet(f);
        \\         if (c == EOP) return error(f, VORBIS_invalid_setup);
        \\         f->comment_list[i][j] = (char) c;
        ,
    },
    // A list that could not be allocated is not walked when the stream is freed.
    .{
        .broken =
        \\   for (i=0; i < p->comment_list_length; ++i) {
        \\      setup_free(p, p->comment_list[i]);
        ,
        .fixed =
        \\   for (i=0; p->comment_list && i < p->comment_list_length; ++i) {
        \\      setup_free(p, p->comment_list[i]);
        ,
    },
    // A power past what an int holds is compared as the floating-point value it is, not converted.
    .{
        .broken =
        \\   if ((int) floor(pow((float) r+1, dim)) <= entries)
        ,
        .fixed =
        \\   if (floor(pow((float) r+1, dim)) <= entries)
        ,
    },
    .{
        .broken =
        \\   if ((int) floor(pow((float) r, dim)) > entries)
        ,
        .fixed =
        \\   if (floor(pow((float) r, dim)) > entries)
        ,
    },
    .{
        .broken =
        \\            c->lookup_values = c->entries * c->dimensions;
        ,
        .fixed =
        \\            if (c->dimensions && c->entries > INT_MAX / c->dimensions) return error(f, VORBIS_invalid_setup);
        \\            c->lookup_values = c->entries * c->dimensions;
        ,
    },
    // A codeword of 31 bits, which a small codebook's linear search masks the accumulator by.
    .{
        .broken =
        \\      if (c->codewords[i] == (f->acc & ((1 << c->codeword_lengths[i])-1))) {
        ,
        .fixed =
        \\      if (c->codewords[i] == (f->acc & ((1u << c->codeword_lengths[i])-1))) {
        ,
    },
    // A sample decoded far out of range overflows the float-to-int trick and its clamp: both are done
    // unsigned, as they wrap.
    .{
        .broken = "(temp.f = (x) + MAGIC(s), temp.i - ADDEND(s))",
        .fixed = "(temp.f = (x) + MAGIC(s), (int) ((uint32) temp.i - ADDEND(s)))",
    },
    .{ .broken = "if ((unsigned int) (v + 32768) > 65535)", .fixed = "if ((unsigned int) v + 32768 > 65535)", .count = 4 },
    // A table of no bytes, or of more than an int addresses — a size that overflowed, which stb passes
    // on as an int — is the stream's fault: refused as a corrupt setup, not reported as out of memory.
    .{
        .broken =
        \\   enum STBVorbisError error;
        \\
        ,
        .fixed =
        \\   enum STBVorbisError error;
        \\   int size_unaddressable;
        \\
        ,
    },
    .{
        .broken =
        \\static int error(vorb *f, enum STBVorbisError e)
        \\{
        \\
        ,
        .fixed =
        \\static int error(vorb *f, enum STBVorbisError e)
        \\{
        \\   if (e == VORBIS_outofmem && f->size_unaddressable) e = VORBIS_invalid_setup;
        \\
        ,
    },
    .{
        .broken =
        \\static void *setup_malloc(vorb *f, int sz)
        \\{
        \\
        ,
        .fixed =
        \\static void *setup_malloc(vorb *f, size_t request)
        \\{
        \\   int sz;
        \\   if (request == 0 || request > INT_MAX - 7) { f->size_unaddressable = 1; return NULL; }
        \\   sz = (int) request;
        \\
        ,
    },
    .{
        .broken =
        \\static void *setup_temp_malloc(vorb *f, int sz)
        \\{
        \\
        ,
        .fixed =
        \\static void *setup_temp_malloc(vorb *f, size_t request)
        \\{
        \\   int sz;
        \\   if (request == 0 || request > INT_MAX - 7) { f->size_unaddressable = 1; return NULL; }
        \\   sz = (int) request;
        \\
        ,
    },
};

/// The fingerprint tool (`src/tools/fingerprint/`), which `fingerprint.zig`'s `makeFingerprint` runs.
fn createFingerprint(b: *std.Build, target: std.Build.ResolvedTarget) *std.Build.Step.Compile {
    return b.addExecutable(.{
        .name = asset_pipeline.artifact_names.fingerprint,
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/tools/fingerprint/main.zig"),
            .target = target,
            .optimize = tool_optimize,
        }),
    });
}

/// The project generator (`src/tools/project_init/`): writes a new project's files and runs nothing
/// else, so it is host-targeted — it runs where the build does — and needs only the registry's format,
/// which writes the project's `registry.json`, and `clap`.
fn createProjectInit(b: *std.Build, host: ToolModules) *std.Build.Step.Compile {
    return b.addExecutable(.{
        .name = "project_init",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/tools/project_init/main.zig"),
            .target = b.graph.host,
            .optimize = tool_optimize,
            .imports = &.{
                .{ .name = "asset", .module = host.asset },
                .{ .name = "clap", .module = host.clap },
            },
        }),
    });
}

/// Dear ImGui and the engine's integration of it, as the public `imgui_integration` module.
///
/// ImGui is compiled from source with the C wrapper dear_bindings made of it, and its Zig bindings
/// generated from that wrapper's description (`imgui.zig`, `build/CLAUDE.md`). Engine-owned, so
/// it is resolved against this builder and a consumer reaches it as `dep.module("imgui_integration")`.
fn createImgui(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    engine_import: std.Build.Module.Import,
    core_import: std.Build.Module.Import,
    math_import: std.Build.Module.Import,
    utils_import: std.Build.Module.Import,
) *std.Build.Module {
    const dear_imgui = imgui_build.createDearImgui(b, target, optimize);

    const integration = b.addModule("imgui_integration", .{
        .root_source_file = b.path("src/imgui/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ engine_import, core_import, math_import, utils_import, .{ .name = "dear_imgui", .module = dear_imgui.module } },
    });
    shaders.embedInternal(b, integration, .imgui, optimize);
    integration.linkLibrary(imgui_build.createImGuizmo(b, target, optimize, dear_imgui.library));
    return integration;
}

/// The platform's own file dialogs, as the public `file_dialog` module (`src/file_dialog/`), with
/// nativefiledialog-extended linked into it (`file_dialog.zig`, `build/CLAUDE.md`).
fn createFileDialog(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) void {
    const file_dialog = b.addModule("file_dialog", .{
        .root_source_file = b.path("src/file_dialog/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    file_dialog.linkLibrary(file_dialog_build.createNfd(b, target, optimize));
}

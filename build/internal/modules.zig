//! The engine's module graph: its modules, its build tools and this repository's test roots.

const std = @import("std");
const shaders = @import("shaders.zig");
const imgui_build = @import("imgui.zig");
const file_dialog_build = @import("file_dialog.zig");
const spirv_cross_build = @import("spirv_cross.zig");
const asset_pipeline = @import("../assets/assets.zig");

/// The mode every tool the build runs is built in, whatever the app's: the shader compiler, vulkan-zig's
/// generator, the registry tool, the baker, the project generator, the fingerprint and ImGui's bindings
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
    /// The Cocoa window system, on a macOS target, exported for its test step: what needs no window.
    cocoa: ?*std.Build.Module,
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
    /// `tests/windows/debug_info.zig`: `utils.pe` on a DLL cross-compiled for Windows here.
    windows_debug_info: *std.Build.Module,
    /// `tests/shaders/committed.zig`: each of the engine's committed shaders against its source compiled
    /// here (`shaders.Internal`).
    committed_shaders: *std.Build.Module,
    /// `bench/physics.zig`, the physics benchmark's root.
    bench_physics: *std.Build.Module,
    /// `bench/render3d.zig`, the 3D renderer's benchmark's root, on Metal: `null` for a target without
    /// it, whose renderer cannot time its passes yet.
    bench_render3d: ?*std.Build.Module,
    /// The device-backed test steps' roots, once per GPU backend the target has: Vulkan's, then
    /// Metal's on macOS.
    gpu: []const DeviceRoots,
};

/// One GPU backend's device-backed roots. None links a window system: a backend names none (the
/// `*_integration` modules do), so a headless device test has nothing to link. Every file but the
/// backend's own imports it as `gpu_backend`, so one file runs on each backend.
pub const DeviceRoots = struct {
    /// The backend's name, as `install_options.gpu` spells it.
    name: []const u8,
    /// The backend module itself — `vulkan_api`, `metal_api` — and its own device tests.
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
};

/// The build tools built for `target`: what the editor carries when it is built for a target other
/// than the host, whose tools `createModules` already makes. `b` is egg-9's own builder, its tool
/// packages fetched (`fetchToolPackages`).
pub fn createTools(b: *std.Build, target: std.Build.ResolvedTarget) Tools {
    const tool_modules = createToolModules(b, target);
    return .{
        .shader_compiler = createShaderCompiler(b, target),
        .shader_converter = spirv_cross_build.createConverter(b, target, tool_optimize),
        .asset_registry = createAssetRegistry(b, tool_modules).tool,
        .asset_baker = createAssetBaker(b, tool_modules),
        .fingerprint = createFingerprint(b, target),
    };
}

/// Whether the packages only the build tools use are fetched, asking for them if not. Lazy, so a
/// project depending on egg-9 — which builds no tools — never fetches glslang; the root build asks
/// first, and configure runs again once they are.
pub fn fetchToolPackages(b: *std.Build) bool {
    const shader_compiler = b.lazyDependency("mr_glsl", .{ .target = b.graph.host, .optimize = tool_optimize });
    const shader_converter = b.lazyDependency("spirv_cross", .{});
    const clap = b.lazyDependency("clap", .{ .target = b.graph.host, .optimize = tool_optimize });
    return shader_compiler != null and shader_converter != null and clap != null;
}

/// The engine's modules, and — `is_root`, this repository's own build, its tool packages fetched
/// (`fetchToolPackages`) — its tools, generator and test and benchmark roots.
pub fn createModules(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, is_root: bool) Modules {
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

    const zigimg_dep = b.dependency("zigimg", .{
        .target = target,
        .optimize = optimize,
    });
    const zigimg_import = std.Build.Module.Import{ .name = "zigimg", .module = zigimg_dep.module("zigimg") };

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
        .imports = &.{ core_import, config_import, asset_import },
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

    //vulkan
    const vk_registry = b.dependency("vulkan_headers", .{}).path("registry/vk.xml");
    // Host-targeted for the same reason: what this dependency contributes is a *generator* that is
    // run to emit `vk.zig`. The module it produces is source, so the app's target is irrelevant here.
    // Its mode is the generator's alone: the `vulkan-zig` module names none, so it takes its importer's.
    const vk_dep = b.dependency("vulkan", .{
        .target = b.graph.host,
        .optimize = tool_optimize,
        .registry = vk_registry,
    });
    const vk_import = std.Build.Module.Import{ .name = "vulkan", .module = vk_dep.module("vulkan-zig") };

    // VMA compiles VulkanMemoryAllocator (and links libc++) inside its own static library. It is
    // handed *this* vulkan module rather than one of its own, so `vk.Buffer` and friends are the
    // same types on both sides of the boundary.
    const vma_dep = b.dependency("vma", .{ .target = target, .optimize = optimize });
    const vma_import = std.Build.Module.Import{ .name = "vma", .module = vma_dep.module("vma") };
    vma_import.module.addImport(vk_import.name, vk_import.module);

    // What every GPU backend is built from, on `core`'s vocabulary, imported by each backend alike.
    const gpu_parts = b.addModule("gpu_parts", .{
        .root_source_file = b.path("src/gpu_parts/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ core_import, math_import, utils_import },
    });
    const gpu_parts_import = std.Build.Module.Import{ .name = "gpu_parts", .module = gpu_parts };

    const vulkan_api = b.addModule("vulkan_api", .{
        .root_source_file = b.path("src/vulkan/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ vk_import, vma_import, core_import, math_import, utils_import, config_import, gpu_parts_import },
    });
    const vulkan_api_import = std.Build.Module.Import{ .name = "vulkan_api", .module = vulkan_api };

    // The Metal backend, for a macOS target alone: darwin-zig generates its bindings from the SDK
    // installed where it builds, which only a Mac has. Absent until the package is fetched, which the
    // lazy dependency asks for, configure then running again. One instance of the bindings, AppKit's
    // included, for every module on them: two would be two sets of types for one class.
    const darwin: ?*std.Build.Module = if (target.result.os.tag != .macos) null else darwin: {
        const darwin_zig = b.lazyDependency("darwin_zig", .{
            .target = target,
            .optimize = optimize,
            .frameworks = @as([]const []const u8, &.{ "Foundation", "Metal", "QuartzCore", "AppKit", "CoreGraphics" }),
            .@"clang-target" = b.fmt("{s}-apple-macos15.0", .{if (target.result.cpu.arch == .aarch64) "arm64" else @tagName(target.result.cpu.arch)}),
        }) orelse break :darwin null;
        break :darwin darwin_zig.module("darwin");
    };
    const metal_api: ?*std.Build.Module = if (darwin) |darwin_module| b.addModule("metal_api", .{
        .root_source_file = b.path("src/metal/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ .{ .name = "darwin", .module = darwin_module }, core_import, math_import, utils_import, config_import, gpu_parts_import },
    }) else null;

    // GLFW, the window system of Linux and Windows, for a target other than macOS alone; and where it
    // meets Vulkan — the loader hint, the WSI extensions, surfaces from windows — so neither imports the
    // other. The runtime of a program on the two is the only importer (`App.create`); its GLFW calls
    // link through `glfw_api`'s library.
    if (target.result.os.tag != .macos) {
        const zglfw_dep = b.dependency("zglfw", .{
            .target = target,
            .optimize = optimize,
            .import_vulkan = true,
        });
        const zglfw_import = std.Build.Module.Import{ .name = "glfw", .module = zglfw_dep.module("root") };
        zglfw_import.module.addImport(vk_import.name, vk_import.module);
        const glfw_api = b.addModule("glfw_api", .{
            .root_source_file = b.path("src/glfw/root.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{ zglfw_import, utils_import, math_import, core_import },
        });
        glfw_api.linkLibrary(zglfw_dep.artifact("glfw"));
        _ = b.addModule("vulkan_glfw_integration", .{
            .root_source_file = b.path("src/vulkan_glfw/root.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{ vk_import, zglfw_import, vulkan_api_import },
        });
    }

    // Cocoa, macOS's own window system, on darwin-zig's AppKit; and where it meets Metal — a layer on a
    // window's view and the display link that calls the program's frames.
    const cocoa_api: ?*std.Build.Module = if (darwin) |darwin_module| b.addModule("cocoa_api", .{
        .root_source_file = b.path("src/cocoa/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ .{ .name = "darwin", .module = darwin_module }, core_import, math_import, utils_import },
    }) else null;
    if (darwin) |darwin_module| _ = b.addModule("metal_cocoa_integration", .{
        .root_source_file = b.path("src/metal_cocoa/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ .{ .name = "darwin", .module = darwin_module }, .{ .name = "cocoa_api", .module = cocoa_api.? } },
    });

    // `asset` for the manifest/handle types, `zigimg` for `asset_manager/image_loader.zig`. No window
    // system or GPU backend: `App.create` adds the ones the app is built on.
    //
    // A *template*, not a module anything is built from: `App.create` resolves it by name through
    // `engine_builder.modules.get("runtime")` — the path a downstream consumer has too — and clones
    // it per app, so binding `"app"` cannot leak between two apps in one graph.
    _ = b.addModule("runtime", .{
        .root_source_file = b.path("src/runtime/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ core_import, math_import, asset_import, zigimg_import, application_import, config_import },
    });

    const imgui = createImgui(b, target, optimize, engine_import, core_import, math_import, utils_import);
    // Imported by name, by the editor (`editor/build.zig`).
    createFileDialog(b, target, optimize);

    const repository: ?Repository = if (!is_root) null else repository: {
        // Host-targeted, not `target`: the tools run *during* the build, so each has to be a binary the
        // build machine can execute. Building one for the app's target breaks every cross-compile.
        const host_modules = createToolModules(b, b.graph.host);
        const registry_tool = createAssetRegistry(b, host_modules);
        const tools: Tools = .{
            .shader_compiler = createShaderCompiler(b, b.graph.host),
            .shader_converter = spirv_cross_build.createConverter(b, b.graph.host, tool_optimize),
            .asset_registry = registry_tool.tool,
            .asset_baker = createAssetBaker(b, host_modules),
            .fingerprint = createFingerprint(b, b.graph.host),
        };

        const runtime_tests = b.createModule(.{
            .root_source_file = b.path("src/runtime/tests.zig"),
            .target = target,
            .optimize = optimize,
            // No `egg-9`: the runtime never names the engine, and neither do its tests. What crosses from
            // the engine into the manager is `asset_set_tests`, under `tests/`.
            .imports = &.{ core_import, asset_import, math_import, zigimg_import, config_import },
        });
        // A progressive JPEG for the image loader's decode test: a fixture beside the pipeline's,
        // embedded since the test root's own directory cannot reach `tests/`.
        runtime_tests.addAnonymousImport("progressive_jpeg_fixture", .{ .root_source_file = b.path("tests/assets/textures/progressive.jpg") });

        // The asset manager alone, rooted at its own file, for a test outside `src/runtime/` to reach —
        // the runtime module itself is a per-app template no test can import.
        const asset_manager_tests_import = std.Build.Module.Import{ .name = "asset_manager", .module = b.createModule(.{
            .root_source_file = b.path("src/runtime/asset_manager/manager.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{ core_import, asset_import, math_import, zigimg_import, config_import },
        }) };
        const asset_set_tests = b.createModule(.{
            .root_source_file = b.path("tests/assets/asset_set.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{ engine_import, asset_manager_tests_import },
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
        const asset_pipeline_tests = b.createModule(.{
            .root_source_file = b.path("tests/assets/pipeline.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{ asset_import, zigimg_import, .{ .name = "fixtures", .module = fixture_options.createModule() } },
        });

        // A tiny Windows DLL, cross-compiled whatever the host is, so `utils.pe` is tested on what
        // Zig's own linker writes. Debug, so it carries a CodeView record and a `.pdb`.
        const windows_dll = b.addLibrary(.{
            .name = "fixture",
            .linkage = .dynamic,
            .root_module = b.createModule(.{
                .root_source_file = b.addWriteFiles().add("fixture.zig", "export fn add(a: i32, b: i32) i32 {\n    return a + b;\n}\n"),
                .target = b.resolveTargetQuery(.{ .cpu_arch = .x86_64, .os_tag = .windows }),
                .optimize = .debug,
            }),
        });
        const windows_debug_info_tests = b.createModule(.{
            .root_source_file = b.path("tests/windows/debug_info.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{utils_import},
        });
        windows_debug_info_tests.addAnonymousImport("windows_dll_fixture", .{ .root_source_file = windows_dll.getEmittedBin() });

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
        const backends = [_]struct { []const u8, ?*std.Build.Module }{ .{ "vulkan", vulkan_api }, .{ "metal", metal_api } };
        var device_roots: std.ArrayList(DeviceRoots) = .empty;
        for (backends, 0..) |entry, index| {
            const name, const optional_backend = entry;
            const backend = optional_backend orelse continue;
            const backend_import = std.Build.Module.Import{ .name = "gpu_backend", .module = backend };
            // Which backend the golden tests run on (`tests/rendering/reference.zig`). The references
            // are one set for every backend, rewritten by the first alone — Vulkan's, which every
            // target has — so two runs never write one file.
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
                    .imports = &.{ engine_import, backend_import, zigimg_import, golden_import, fixtures_import },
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
                    .imports = &.{ engine_import, backend_import, asset_manager_tests_import, asset_import, fixtures_import },
                }),
                .world3d = b.createModule(.{
                    .root_source_file = b.path("tests/world/world3d.zig"),
                    .target = target,
                    .optimize = optimize,
                    .imports = &.{ engine_import, backend_import, asset_manager_tests_import, asset_import, fixtures_import },
                }),
            }) catch @panic("OOM");
        }
        const tests: TestRoots = .{
            .runtime = runtime_tests,
            .asset_pipeline = asset_pipeline_tests,
            .asset_set = asset_set_tests,
            .windows_debug_info = windows_debug_info_tests,
            .committed_shaders = committed_shaders_tests,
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
        .cocoa = cocoa_api,
        .repository = repository,
    };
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
/// `utils`, `clap` and `zigimg`, made with `b.createModule` — never a second `b.addModule("asset", …)`,
/// which would overwrite the public entry a consumer resolves. Handing a tool a module of another
/// target miscompiles quietly on a cross-compile (`build/CLAUDE.md`, known hazards).
const ToolModules = struct {
    target: std.Build.ResolvedTarget,
    asset: *std.Build.Module,
    utils: *std.Build.Module,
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
        // Argument parsing. A tool dependency only — nothing at runtime uses it.
        .clap = (b.lazyDependency("clap", .{ .target = target, .optimize = tool_optimize }) orelse unreachable).module("clap"),
        // The baker writes a font's page as a PNG with the decoder the runtime reads it with.
        .zigimg = b.dependency("zigimg", .{ .target = target, .optimize = tool_optimize }).module("zigimg"),
    };
}

/// The GLSL compiler, `mr_glsl`, which builds glslang and SPIRV-Tools from source.
fn createShaderCompiler(b: *std.Build, target: std.Build.ResolvedTarget) *std.Build.Step.Compile {
    const dependency = b.lazyDependency("mr_glsl", .{ .target = target, .optimize = tool_optimize }) orelse unreachable;
    return dependency.artifact(asset_pipeline.artifact_names.shader_compiler);
}

/// The baker (`src/tools/asset_baker/`): a source into an artifact of another shape — a TrueType
/// face into a distance-field page and its layout, a glTF model into a mesh or a collision mesh. Built for `tools.target`
/// as the registry tool is, and apart from it because it links C, each a plain source package pinned
/// by commit and compiled with a shim the Zig side declares by hand: stb_truetype (public domain) with
/// `font/truetype_shim.c`, and cgltf (MIT) and MikkTSpace (zlib) with `model/gltf_shim.c`; and
/// meshoptimizer (MIT), pinned by tag, whose plain C interface `mesh/meshopt.zig` declares with no shim.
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
    gltf.root_module.addCSourceFile(.{ .file = patchMikkTSpace(b, mikktspace) });
    gltf.root_module.addCSourceFile(.{ .file = b.path("src/tools/asset_baker/model/gltf_shim.c") });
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
    const root_module = b.createModule(.{
        .root_source_file = b.path("src/tools/asset_baker/main.zig"),
        .target = tools.target,
        .optimize = tool_optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "asset", .module = tools.asset },
            .{ .name = "clap", .module = tools.clap },
            .{ .name = "zigimg", .module = tools.zigimg },
        },
    });
    root_module.linkLibrary(truetype);
    root_module.linkLibrary(gltf);
    root_module.linkLibrary(meshopt);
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

/// MikkTSpace's source as pinned, but for one fix: its quicksorts rotate their seed by
/// `seed >> (32 - t)`, a shift by 32 when `t` is 0 — undefined in C, and a trap under the sanitizer on
/// meshes whose seed reaches it (a cube does). Masked to `(32 - t) & 31`, the shift x86 and arm64 make
/// of it anyway. Read from the package at configure time; the build fails if the line is not there
/// twice, so an upstream change is seen rather than compiled unpatched.
fn patchMikkTSpace(b: *std.Build, mikktspace: *std.Build.Dependency) std.Build.LazyPath {
    const root = mikktspace.builder.root;
    const path = b.pathJoin(&.{ root.sub_path, "mikktspace.c" });
    const source = root.root_dir.handle.readFileAlloc(b.graph.io, path, b.allocator, .limited(1 << 20)) catch |err| {
        std.debug.panic("failed to read MikkTSpace's source '{s}': {t}", .{ path, err });
    };
    const broken = "t=(uSeed<<t)|(uSeed>>(32-t));";
    if (std.mem.count(u8, source, broken) != 2) std.debug.panic("MikkTSpace's source no longer rotates its seed as patchMikkTSpace fixes; look again", .{});
    const fixed = std.mem.replaceOwned(u8, b.allocator, source, broken, "t=(uSeed<<t)|(uSeed>>((32-t)&31));") catch @panic("OOM");
    return b.addWriteFiles().add("mikktspace.c", fixed);
}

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

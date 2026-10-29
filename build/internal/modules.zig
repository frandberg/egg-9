//! The engine's module graph: its modules, its build tools and this repository's test roots.

const std = @import("std");
const shaders = @import("shaders.zig");
const asset_pipeline = @import("../assets/assets.zig");

/// The engine's build products: the modules an app links against, the build tools the asset pipeline
/// and the project generator run, the modules only a test step reads, and this repository's test and
/// benchmark roots.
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
    shader_compiler: *std.Build.Step.Compile,
    asset_registry: *std.Build.Step.Compile,
    /// The baker: a source into an artifact of another shape, run per entry (`build/assets/assets.zig`).
    asset_baker: *std.Build.Step.Compile,
    /// The project generator (`src/tools/project_init/`): a new project's directory, run by
    /// `zig build new-project` and the editor's New project. Not installed: nothing downstream finds it
    /// by name.
    project_init: *std.Build.Step.Compile,
    /// The registry operations `asset_registry` writes through, built for the host as the tool is.
    /// Exported only so `build.zig` can give it a test step: a module's tests are not collected by a
    /// root that merely imports it, so `asset_registry`'s step does not cover this one.
    host_registry_ops: *std.Build.Module,
    /// Exported only so `build.zig` can give it a test step: `engine` merely imports it, and a
    /// module's tests are not collected by a root that merely imports it.
    math: *std.Build.Module,
    /// Dear ImGui on the engine — `src/imgui/`, with ImGui built here (`createDearImgui`). What the editor builds its
    /// UI on; any app can import it.
    imgui: *std.Build.Module,
    /// The test and benchmark roots — this repository's own, built only when it is the root build. A
    /// project depending on egg-9 configures the engine and nothing else: the roots read fixtures
    /// (`tests/assets/registry.json`) a fetched package does not carry, and building them for every
    /// consumer's configure would cost it for nothing.
    tests: ?TestRoots,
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
    /// `bench/physics.zig`, the physics benchmark's root.
    bench_physics: *std.Build.Module,
    /// Roots for the device-backed test steps. None links GLFW: the Vulkan backend names no window
    /// system (`vulkan_glfw_integration` does that), so a headless device test has nothing to link.
    gpu: struct {
        /// `vulkan_api` itself, the module every app's runtime imports.
        vulkan: *std.Build.Module,
        /// `tests/rendering/golden.zig`: the engine's render systems against a real device, read back to pixels.
        golden: *std.Build.Module,
        /// `tests/rendering/imgui.zig`: the ImGui renderer the same way.
        imgui_golden: *std.Build.Module,
        /// `tests/world/world.zig`: the engine's live world, which draws through a renderer and so
        /// needs a device.
        world: *std.Build.Module,
    },
};

/// The engine's modules and tools, and — `with_tests` — this repository's test and benchmark roots.
pub fn createModules(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, with_tests: bool) Modules {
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
    // of another target miscompiles quietly (`HostModules`).
    _ = b.addModule("registry_ops", .{
        .root_source_file = b.path("src/tools/asset_registry/ops.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ asset_import, utils_import },
    });

    const host_modules = createHostModules(b, optimize);
    const registry_tool = createAssetRegistry(b, optimize, host_modules);
    b.installArtifact(registry_tool.tool);
    const asset_baker = createAssetBaker(b, optimize, host_modules);
    // Installed for the reason the shader compiler is (below): `Tools.get` finds it only installed.
    b.installArtifact(asset_baker);
    const project_init = createProjectInit(b, optimize, host_modules);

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
    // What built these modules, which a game library and the editor loading it must share
    // (`application.library`): the compiler, the target, the mode and the engine's sources, hashed.
    application.addAnonymousImport("fingerprint", .{ .root_source_file = makeFingerprint(b, target, optimize) });

    // The one GLSL compiler: the engine's internal shaders below, and an app's registry assets via
    // `Modules.shader_compiler`.
    // Host-targeted, not `target`: this runs *during* the build, so it has to be a binary the
    // build machine can execute. Building it for the app's target breaks every cross-compile.
    const shader_compiler = b.dependency("mr_glsl", .{
        .target = b.graph.host,
        .optimize = optimize,
    }).artifact(asset_pipeline.artifact_names.shader_compiler);
    // Installed so downstream consumers can reach it: `std.Build.Dependency.artifact` only searches
    // a dependency's *install* steps, so an artifact that is never installed is invisible to them.
    // That is what lets `assets.Tools.get(dep)` work. It has no runtime role otherwise.
    b.installArtifact(shader_compiler);

    const engine = b.addModule("egg-9", .{
        .root_source_file = b.path("src/engine/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ asset_import, core_import, math_import, utils_import },
    });
    // A fixture beside the tests that read it, covering all four frame shapes: plain, trimmed,
    // rotated, and rotated-and-trimmed — the rotation and trim conventions this engine picks rather
    // than reads. Not the platformer's atlas, which has nothing rotated or trimmed. Only the layout is
    // needed: the tests parse it and synthesise a page handle, never loading pixels, so there is no
    // PNG beside it and no registry entry.
    core.addAnonymousImport("atlas_test_layout", .{
        .root_source_file = b.path("src/core/assets/frame_shapes_test_atlas.json"),
    });

    // Attached here, not by the caller: `egg-9` does not compile without them, so handing it out
    // before they exist would hand out a broken module.
    attachInternalShaders(b, engine, shader_compiler, optimize);
    const engine_import = std.Build.Module.Import{ .name = "egg-9", .module = engine };

    //vulkan
    const vk_registry = b.dependency("vulkan_headers", .{}).path("registry/vk.xml");
    // Host-targeted for the same reason: what this dependency contributes is a *generator* that is
    // run to emit `vk.zig`. The module it produces is source, so the app's target is irrelevant here.
    const vk_dep = b.dependency("vulkan", .{
        .target = b.graph.host,
        .optimize = optimize,
        .registry = vk_registry,
    });
    const vk_import = std.Build.Module.Import{ .name = "vulkan", .module = vk_dep.module("vulkan-zig") };

    // VMA compiles VulkanMemoryAllocator (and links libc++) inside its own static library. It is
    // handed *this* vulkan module rather than one of its own, so `vk.Buffer` and friends are the
    // same types on both sides of the boundary.
    const vma_dep = b.dependency("vma", .{ .target = target, .optimize = optimize });
    const vma_import = std.Build.Module.Import{ .name = "vma", .module = vma_dep.module("vma") };
    vma_import.module.addImport(vk_import.name, vk_import.module);

    //glfw
    const zglfw_dep = b.dependency("zglfw", .{
        .target = target,
        .optimize = optimize,
        .import_vulkan = true,
    });
    const zglfw_import = std.Build.Module.Import{ .name = "glfw", .module = zglfw_dep.module("root") };
    zglfw_import.module.addImport(vk_import.name, vk_import.module);

    const vulkan_api = b.addModule("vulkan_api", .{
        .root_source_file = b.path("src/vulkan/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ vk_import, vma_import, core_import, math_import, utils_import, config_import },
    });
    const vulkan_api_import = std.Build.Module.Import{ .name = "vulkan_api", .module = vulkan_api };

    const glfw_api = b.addModule("glfw_api", .{
        .root_source_file = b.path("src/glfw/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ zglfw_import, utils_import, math_import, core_import },
    });
    const glfw_lib = zglfw_dep.artifact("glfw");
    glfw_api.linkLibrary(glfw_lib);
    const glfw_api_import = std.Build.Module.Import{ .name = "glfw_api", .module = glfw_api };

    // Where the two backends meet — the loader hint, the WSI extensions, surfaces from windows — so
    // neither imports the other. The runtime, which holds one of each, is the only importer. Its GLFW
    // calls link through `glfw_api`'s library, which every runtime has.
    const vulkan_glfw = b.addModule("vulkan_glfw_integration", .{
        .root_source_file = b.path("src/vulkan_glfw/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ vk_import, zglfw_import, vulkan_api_import },
    });
    const vulkan_glfw_import = std.Build.Module.Import{ .name = "vulkan_glfw_integration", .module = vulkan_glfw };

    // `asset` for the manifest/handle types, `zigimg` for `asset_manager/image_loader.zig`.
    //
    // A *template*, not a module anything is built from: `App.create` resolves it by name through
    // `engine_builder.modules.get("runtime")` — the path a downstream consumer has too — and clones
    // it per app, so binding `"app"` cannot leak between two apps in one graph.
    _ = b.addModule("runtime", .{
        .root_source_file = b.path("src/runtime/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ vulkan_api_import, glfw_api_import, vulkan_glfw_import, core_import, math_import, asset_import, zigimg_import, application_import, config_import },
    });

    const imgui = createImgui(b, target, optimize, engine_import, core_import, math_import, utils_import, shader_compiler);
    // Imported by name, by the editor (`editor/build.zig`).
    createFileDialog(b, target, optimize);

    const tests: ?TestRoots = if (!with_tests) null else tests: {
        const golden_tests = b.createModule(.{
            .root_source_file = b.path("tests/rendering/golden.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{ engine_import, vulkan_api_import, zigimg_import },
        });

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
        const fixture_artifacts = asset_pipeline.createArtifacts(b, shader_compiler, asset_baker, fixture_registry, optimize);
        const fixture_options = b.addOptions();
        fixture_options.addOptionPathDirectory("artifact_root", fixture_artifacts);
        // Where the fixtures' sources are, relative to the build root the test runs in: what a copied
        // artifact is compared with.
        fixture_options.addOption([]const u8, "source_root", std.fs.path.dirname(fixture_registry).?);
        fixture_options.addOptionPath("manifest", asset_pipeline.createManifest(b, registry_tool.tool, fixture_registry, fixture_artifacts));
        // The golden test draws text in the fixtures' baked font, read from their artifacts as the
        // pipeline test reads them.
        golden_tests.addImport("fixtures", fixture_options.createModule());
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

        const bench_physics = b.createModule(.{
            .root_source_file = b.path("bench/physics.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{engine_import},
        });

        const imgui_golden_tests = b.createModule(.{
            .root_source_file = b.path("tests/rendering/imgui.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{ engine_import, vulkan_api_import, zigimg_import, .{ .name = "imgui_integration", .module = imgui } },
        });
        // The world on a device, over the real asset manager for a scene with prefabs.
        const world_tests = b.createModule(.{
            .root_source_file = b.path("tests/world/world.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{ engine_import, vulkan_api_import, asset_manager_tests_import },
        });
        break :tests .{
            .runtime = runtime_tests,
            .asset_pipeline = asset_pipeline_tests,
            .asset_set = asset_set_tests,
            .windows_debug_info = windows_debug_info_tests,
            .bench_physics = bench_physics,
            .gpu = .{
                .vulkan = vulkan_api,
                .golden = golden_tests,
                .imgui_golden = imgui_golden_tests,
                .world = world_tests,
            },
        };
    };

    return .{
        .engine = engine,
        .application = application,
        .imgui = imgui,
        .asset = assets,
        .utils = utils,
        .core = core,
        .shader_compiler = shader_compiler,
        .asset_registry = registry_tool.tool,
        .asset_baker = asset_baker,
        .project_init = project_init,
        .host_registry_ops = registry_tool.ops,
        .math = math,
        .tests = tests,
    };
}

/// The registry tool (`src/tools/asset_registry/`): everything that touches `registry.json`, plus the
/// two generators that need an asset's uuid. Run as `zig build asset-reg -- …`, and installed, so it
/// can be run directly and `Tools.get` finds it.
///
/// `ops` is a module of its own (`src/tools/asset_registry/CLAUDE.md`), so it needs its own test
/// step: a module's tests are not collected by a root that merely imports it.
///
/// Host-targeted, as the shader compiler is: it runs *during* the build, so building it for the app's
/// target breaks every cross-compile. Its `asset` and `clap` are the host instances every build tool
/// shares (`createHostModules`).
fn createAssetRegistry(b: *std.Build, optimize: std.builtin.OptimizeMode, host: HostModules) struct {
    tool: *std.Build.Step.Compile,
    ops: *std.Build.Module,
} {
    const asset_import = std.Build.Module.Import{ .name = "asset", .module = host.asset };

    const ops = b.createModule(.{
        .root_source_file = b.path("src/tools/asset_registry/ops.zig"),
        .target = b.graph.host,
        .optimize = optimize,
        .imports = &.{ asset_import, .{ .name = "utils", .module = host.utils } },
    });

    return .{
        .ops = ops,
        .tool = b.addExecutable(.{
            .name = asset_pipeline.artifact_names.asset_registry,
            .root_module = b.createModule(.{
                .root_source_file = b.path("src/tools/asset_registry/main.zig"),
                .target = b.graph.host,
                .optimize = optimize,
                .imports = &.{
                    asset_import,
                    .{ .name = "registry_ops", .module = ops },
                    .{ .name = "clap", .module = host.clap },
                },
            }),
        }),
    };
}

/// What the build tools import, built for the host: private instances of `asset`, `utils`, `clap`
/// and `zigimg`, made with `b.createModule` — never a second `b.addModule("asset", …)`, which would
/// overwrite the public entry a consumer resolves. Handing a host tool an app-targeted module
/// miscompiles quietly on a cross-compile (`build/CLAUDE.md`, known hazards).
const HostModules = struct {
    asset: *std.Build.Module,
    utils: *std.Build.Module,
    clap: *std.Build.Module,
    zigimg: *std.Build.Module,
};

fn createHostModules(b: *std.Build, optimize: std.builtin.OptimizeMode) HostModules {
    const utils = b.createModule(.{
        .root_source_file = b.path("src/utils/root.zig"),
        .target = b.graph.host,
        .optimize = optimize,
    });
    return .{
        .asset = b.createModule(.{
            .root_source_file = b.path("src/assets/root.zig"),
            .target = b.graph.host,
            .optimize = optimize,
            .imports = &.{.{ .name = "utils", .module = utils }},
        }),
        .utils = utils,
        // Argument parsing. A host-tool dependency only — nothing at runtime uses it.
        .clap = b.dependency("clap", .{ .target = b.graph.host, .optimize = optimize }).module("clap"),
        // The baker writes a font's page as a PNG with the decoder the runtime reads it with.
        .zigimg = b.dependency("zigimg", .{ .target = b.graph.host, .optimize = optimize }).module("zigimg"),
    };
}

/// The baker (`src/tools/asset_baker/`): a source into an artifact of another shape — a TrueType
/// face into a distance-field page and its layout. Host-targeted and installed, as the registry tool
/// is, and apart from it because it links C: stb_truetype, a plain source package pinned by commit
/// (public domain), compiled with the shim `font/truetype_shim.c` the Zig side declares by hand.
fn createAssetBaker(b: *std.Build, optimize: std.builtin.OptimizeMode, host: HostModules) *std.Build.Step.Compile {
    const stb = b.dependency("stb", .{});
    const root_module = b.createModule(.{
        .root_source_file = b.path("src/tools/asset_baker/main.zig"),
        .target = b.graph.host,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "asset", .module = host.asset },
            .{ .name = "clap", .module = host.clap },
            .{ .name = "zigimg", .module = host.zigimg },
        },
    });
    root_module.addIncludePath(stb.path(""));
    root_module.addCSourceFile(.{ .file = b.path("src/tools/asset_baker/font/truetype_shim.c") });
    return b.addExecutable(.{
        .name = asset_pipeline.artifact_names.asset_baker,
        .root_module = root_module,
    });
}

/// The engine's fingerprint (`src/tools/fingerprint/`), as a Zig file: a hash of the compiler, the
/// target, the mode and every file under `src/`. **Run on every build**, since its input is a source
/// tree no step can list — a directory argument hashes only its path. Its output is the same bytes
/// while nothing changed, so what imports it is not rebuilt.
fn makeFingerprint(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) std.Build.LazyPath {
    const tool = b.addExecutable(.{
        .name = "fingerprint",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/tools/fingerprint/main.zig"),
            .target = b.graph.host,
            // Optimised whatever the mode: it hashes all of `src/` on every build, about ten times
            // slower in a debug build.
            .optimize = .ReleaseFast,
        }),
    });
    const run = b.addRunArtifact(tool);
    run.has_side_effects = true;
    run.addArg(b.fmt("--zig={s}", .{@import("builtin").zig_version_string}));
    run.addArg(b.fmt("--target={s}", .{target.result.zigTriple(b.allocator) catch @panic("OOM")}));
    run.addArg(b.fmt("--optimize={t}", .{optimize}));
    const output = run.addPrefixedOutputFileArg("--output=", "fingerprint.zig");
    run.addArg(b.root.joinString(b.allocator, "src") catch @panic("OOM"));
    return output;
}

/// The project generator (`src/tools/project_init/`): writes a new project's files and runs nothing
/// else, so it is host-targeted — it runs where the build does — and needs only the registry's format,
/// which writes the project's `registry.json`, and `clap`.
fn createProjectInit(b: *std.Build, optimize: std.builtin.OptimizeMode, host: HostModules) *std.Build.Step.Compile {
    return b.addExecutable(.{
        .name = "project_init",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/tools/project_init/main.zig"),
            .target = b.graph.host,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "asset", .module = host.asset },
                .{ .name = "clap", .module = host.clap },
            },
        }),
    });
}

/// `Renderer2D`'s passes (`src/engine/renderer2d/`) `@embedFile` these, so they are part of `egg-9`
/// module rather than an app-level concern.
fn attachInternalShaders(
    b: *std.Build,
    engine: *std.Build.Module,
    shader_compiler: *std.Build.Step.Compile,
    optimize: std.builtin.OptimizeMode,
) void {
    // `bindless.glsl`, the global tables' declaration, lives beside the interface it describes; the
    // includes the renderer's shaders share (`color.glsl`, `quad.glsl`, …) beside those shaders.
    const engine_includes = [_]std.Build.LazyPath{ b.path("src/core/gpu"), b.path("src/engine/renderer2d/shaders") };
    engine.addAnonymousImport("batch_vert_shader", .{
        .root_source_file = shaders.compileShader(b, shader_compiler, optimize, b.path("src/engine/renderer2d/shaders/batch.vert"), .vertex, "batch.vert.spv", &engine_includes),
    });
    engine.addAnonymousImport("batch_frag_shader", .{
        .root_source_file = shaders.compileShader(b, shader_compiler, optimize, b.path("src/engine/renderer2d/shaders/batch.frag"), .fragment, "batch.frag.spv", &engine_includes),
    });
    engine.addAnonymousImport("batch_lit_frag_shader", .{
        .root_source_file = shaders.compileShader(b, shader_compiler, optimize, b.path("src/engine/renderer2d/shaders/batch_lit.frag"), .fragment, "batch_lit.frag.spv", &engine_includes),
    });
    engine.addAnonymousImport("fullscreen_vert_shader", .{
        .root_source_file = shaders.compileShader(b, shader_compiler, optimize, b.path("src/engine/renderer2d/shaders/fullscreen.vert"), .vertex, "fullscreen.vert.spv", &engine_includes),
    });
    engine.addAnonymousImport("fullscreen_frag_shader", .{
        .root_source_file = shaders.compileShader(b, shader_compiler, optimize, b.path("src/engine/renderer2d/shaders/fullscreen.frag"), .fragment, "fullscreen.frag.spv", &engine_includes),
    });
    engine.addAnonymousImport("light_vert_shader", .{
        .root_source_file = shaders.compileShader(b, shader_compiler, optimize, b.path("src/engine/renderer2d/shaders/light.vert"), .vertex, "light.vert.spv", &engine_includes),
    });
    engine.addAnonymousImport("light_frag_shader", .{
        .root_source_file = shaders.compileShader(b, shader_compiler, optimize, b.path("src/engine/renderer2d/shaders/light.frag"), .fragment, "light.frag.spv", &engine_includes),
    });
    engine.addAnonymousImport("bloom_down_frag_shader", .{
        .root_source_file = shaders.compileShader(b, shader_compiler, optimize, b.path("src/engine/renderer2d/shaders/bloom_down.frag"), .fragment, "bloom_down.frag.spv", &engine_includes),
    });
    engine.addAnonymousImport("bloom_up_frag_shader", .{
        .root_source_file = shaders.compileShader(b, shader_compiler, optimize, b.path("src/engine/renderer2d/shaders/bloom_up.frag"), .fragment, "bloom_up.frag.spv", &engine_includes),
    });
    engine.addAnonymousImport("background_frag_shader", .{
        .root_source_file = shaders.compileShader(b, shader_compiler, optimize, b.path("src/engine/renderer2d/shaders/background.frag"), .fragment, "background.frag.spv", &engine_includes),
    });
}

/// Dear ImGui and the engine's integration of it, as the public `imgui_integration` module.
///
/// ImGui is compiled from source with the C wrapper dear_bindings made of it, and its Zig bindings
/// generated from that wrapper's description (`createDearImgui`, `build/CLAUDE.md`). Engine-owned, so
/// it is resolved against this builder and a consumer reaches it as `dep.module("imgui_integration")`.
fn createImgui(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    engine_import: std.Build.Module.Import,
    core_import: std.Build.Module.Import,
    math_import: std.Build.Module.Import,
    utils_import: std.Build.Module.Import,
    shader_compiler: *std.Build.Step.Compile,
) *std.Build.Module {
    const dear_imgui = createDearImgui(b, target, optimize);

    const integration = b.addModule("imgui_integration", .{
        .root_source_file = b.path("src/imgui/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ engine_import, core_import, math_import, utils_import, .{ .name = "dear_imgui", .module = dear_imgui.module } },
    });
    const engine_includes = [_]std.Build.LazyPath{b.path("src/core/gpu")};
    integration.addAnonymousImport("imgui_vert_shader", .{
        .root_source_file = shaders.compileShader(b, shader_compiler, optimize, b.path("src/imgui/gui/shaders/imgui.vert"), .vertex, "imgui.vert.spv", &engine_includes),
    });
    integration.addAnonymousImport("imgui_frag_shader", .{
        .root_source_file = shaders.compileShader(b, shader_compiler, optimize, b.path("src/imgui/gui/shaders/imgui.frag"), .fragment, "imgui.frag.spv", &engine_includes),
    });
    integration.linkLibrary(createImGuizmo(b, target, optimize, dear_imgui.library));
    return integration;
}

/// How Dear ImGui is compiled — ImGui, its C wrapper and ImGuizmo alike. ImGuizmo reads ImGui's
/// structs directly (`imgui_internal.h`), so a different `IMGUI_USER_CONFIG`,
/// `IMGUI_DISABLE_OBSOLETE_FUNCTIONS` or `IMGUI_USE_WCHAR32` would change their layouts with no error.
const imgui_flags: []const []const u8 = &.{
    "-fno-exceptions",
    "-fno-rtti",
    "-fno-threadsafe-statics",
    "-DIMGUI_USER_CONFIG=\"imconfig_zig.h\"",
    "-DIMGUI_DISABLE_OBSOLETE_FUNCTIONS=1",
    "-DIMGUI_USE_WCHAR32=1",
};

/// Where Dear ImGui's bindings live: the generator, its templates, the C wrapper dear_bindings made
/// and the config every ImGui source is compiled with (`src/tools/imgui_bindings/CLAUDE.md`).
const imgui_bindings_dir = "src/tools/imgui_bindings/";

const DearImgui = struct {
    /// The generated Zig bindings, with the library linked.
    module: *std.Build.Module,
    /// ImGui and its C wrapper, for what else links against ImGui (ImGuizmo); its headers installed.
    library: *std.Build.Step.Compile,
};

/// Dear ImGui from source (`imgui`, the docking branch) with its C wrapper
/// (`src/tools/imgui_bindings/dear_bindings/`), and Zig bindings generated from the wrapper's
/// description by `generate.zig`, a host tool run at build time.
fn createDearImgui(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) DearImgui {
    const upstream = b.dependency("imgui", .{});
    const library = b.addLibrary(.{
        .name = "dear_imgui",
        .root_module = b.createModule(.{
            .target = target,
            // C++ in debug is slow, and ImGui's own asserts are what matter.
            .optimize = if (optimize == .debug) .safe else optimize,
            .link_libc = true,
        }),
    });
    const include = b.path(imgui_bindings_dir ++ "include");
    library.root_module.addIncludePath(upstream.path(""));
    library.root_module.addIncludePath(include);
    library.installHeadersDirectory(include, "", .{});
    library.installHeadersDirectory(upstream.path(""), "", .{});
    library.root_module.addCSourceFiles(.{
        .root = upstream.path(""),
        // The demo too: the wrapper calls it, so it must link, and an app may show it.
        .files = &.{ "imgui.cpp", "imgui_demo.cpp", "imgui_draw.cpp", "imgui_tables.cpp", "imgui_widgets.cpp" },
        .flags = imgui_flags,
    });
    library.root_module.addCSourceFiles(.{
        .root = b.path(imgui_bindings_dir ++ "dear_bindings"),
        .files = &.{ "dcimgui.cpp", "dcimgui_internal.cpp" },
        .flags = imgui_flags,
    });

    const generator = b.addExecutable(.{
        .name = "imgui_bindings",
        .root_module = b.createModule(.{
            .root_source_file = b.path(imgui_bindings_dir ++ "generate.zig"),
            .target = b.graph.host,
            .optimize = optimize,
        }),
    });
    const generate = b.addRunArtifact(generator);
    generate.addFileArg(b.path(imgui_bindings_dir ++ "dear_bindings/dcimgui.json"));
    const bindings = generate.addOutputFileArg("dear_imgui.zig");
    generate.addFileArg(b.path(imgui_bindings_dir ++ "templates/cimgui_prefix.zig.template"));
    generate.addFileArg(b.path(imgui_bindings_dir ++ "templates/cimgui_postfix.zig.template"));
    generate.addFileArg(b.path(imgui_bindings_dir ++ "dear_bindings/dcimgui_internal.json"));
    const module = b.createModule(.{ .root_source_file = bindings, .target = target, .optimize = optimize });
    module.linkLibrary(library);
    return .{ .module = module, .library = library };
}

/// The platform's own file dialogs, as the public `file_dialog` module (`src/file_dialog/`), with
/// nativefiledialog-extended linked into it (`build/CLAUDE.md`).
fn createFileDialog(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) void {
    const file_dialog = b.addModule("file_dialog", .{
        .root_source_file = b.path("src/file_dialog/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    file_dialog.linkLibrary(createNfd(b, target, optimize));
}

/// nativefiledialog-extended (zlib), a plain source package pinned by tag: the one source per OS its
/// own CMake build picks, Linux's the desktop portal's (`build/CLAUDE.md`).
fn createNfd(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Step.Compile {
    const upstream = b.dependency("nfd", .{});
    const library = b.addLibrary(.{
        .name = "nfd",
        .root_module = b.createModule(.{
            .target = target,
            // As ImGuizmo: C++ in debug is slow, and the library's own checks are what matter.
            .optimize = if (optimize == .debug) .safe else optimize,
            .link_libc = true,
        }),
    });
    const module = library.root_module;
    module.addIncludePath(upstream.path("src/include"));
    // As its CMake build compiles it with GCC or Clang.
    const cpp_flags: []const []const u8 = &.{ "-fno-exceptions", "-fno-rtti" };
    switch (target.result.os.tag) {
        .macos => {
            // No type filters are asked for: the filter API of macOS 11 and its framework go unused.
            module.addCSourceFile(.{ .file = upstream.path("src/nfd_cocoa.m"), .flags = &.{"-DNFD_MACOS_ALLOWEDCONTENTTYPES=0"} });
            module.linkFramework("AppKit", .{});
        },
        .windows => {
            module.link_libcpp = true;
            module.addCSourceFile(.{ .file = upstream.path("src/nfd_win.cpp"), .flags = cpp_flags });
            for ([_][]const u8{ "ole32", "uuid", "shell32" }) |system| module.linkSystemLibrary(system, .{});
        },
        .linux => {
            module.link_libcpp = true;
            module.addCSourceFile(.{ .file = upstream.path("src/nfd_portal.cpp"), .flags = cpp_flags ++ &[_][]const u8{"-DNFD_PORTAL"} });
            module.linkSystemLibrary("dbus-1", .{});
        },
        else => std.debug.panic("file_dialog: nativefiledialog-extended has no backend for {t}", .{target.result.os.tag}),
    }
    return library;
}

/// ImGuizmo — transform gizmos drawn with ImGui — plus the C shim `src/imgui/gizmo/gizmo.zig` calls.
///
/// **Compiled against our ImGui, with its exact flags** (`imgui_flags`): ImGuizmo reads ImGui's
/// structs directly, so a different config would change their layouts with no error. Linking the
/// ImGui library brings its headers. ImGuizmo has no `build.zig`, so it is a plain source package
/// pinned by commit (MIT licence).
fn createImGuizmo(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    imgui_library: *std.Build.Step.Compile,
) *std.Build.Step.Compile {
    const upstream = b.dependency("imguizmo", .{});
    const library = b.addLibrary(.{
        .name = "imguizmo",
        .root_module = b.createModule(.{
            .target = target,
            // As ImGui is built: C++ in debug is slow and its own asserts are what matter.
            .optimize = if (optimize == .debug) .safe else optimize,
            .link_libc = true,
        }),
    });
    library.root_module.linkLibrary(imgui_library);
    library.root_module.addIncludePath(upstream.path("src"));
    library.root_module.addCSourceFile(.{ .file = upstream.path("src/ImGuizmo.cpp"), .flags = imgui_flags });
    library.root_module.addCSourceFile(.{ .file = b.path("src/imgui/gizmo/shim.cpp"), .flags = imgui_flags });
    return library;
}

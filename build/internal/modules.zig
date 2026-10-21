const std = @import("std");
const shaders = @import("shaders.zig");
const asset_pipeline = @import("../assets/assets.zig");

/// The engine's build products: the modules an app links against, plus the shader compiler that
/// both the engine's own shaders and an app's asset pipeline go through.
///
/// Only what has a reader — add a module back here when something needs it. `runtime` is absent
/// on purpose: `App.create` resolves it by name, the same way a consumer would.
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
    /// The registry operations `asset_registry` writes through. Exported only so `build.zig` can give
    /// it a test step: a module's tests are not collected by a root that merely imports it, so
    /// `asset_registry`'s step does not cover this one.
    registry_ops: *std.Build.Module,
    /// The same registry operations built for the app's target on the public `asset`, for an app that
    /// registers what it makes — the editor. The host instance above is the tool's: handing a
    /// compilation a module of another target miscompiles quietly (`HostModules`).
    registry: *std.Build.Module,
    /// Exported only so `build.zig` can give it a test step — `Transform.zig`'s test was being
    /// collected by nothing, which is the hazard the comment on `addTests` warns about.
    math: *std.Build.Module,
    /// Dear ImGui on the engine — `src/imgui/`, with ImGui from `dear_imgui_zig`. What the editor builds its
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
    /// neither of which a test has. Covers what works without a GPU or a window — the asset manager's
    /// scenes, tilemaps and manifest, and the pure pieces the run loop keeps.
    runtime: *std.Build.Module,
    /// `tests/assets/pipeline.zig`: the asset pipeline end to end on fixtures of its own
    /// (`tests/assets/`) — the real `createArtifacts` and `createManifest` over a registry that is no
    /// app's, handed to the test as the `fixtures` options.
    asset_pipeline: *std.Build.Module,
    /// `tests/assets/asset_set.zig`: the engine's `AssetSet` and scene format against the runtime's
    /// real asset manager — tests that cross modules, so neither module's own test root holds them.
    asset_set: *std.Build.Module,
    /// `bench/physics.zig`, the physics benchmark's root.
    bench_physics: *std.Build.Module,
    /// Roots for the device-backed test steps. None links GLFW: the Vulkan backend names no window
    /// system (`vulkan_glfw_integration` does that), so a headless device test has nothing to link.
    gpu: struct {
        /// `vulkan_api` itself. It was a second instance, only so a GLFW link it needed would not ride
        /// on the module every app imports.
        vulkan: *std.Build.Module,
        /// `tests/rendering/golden.zig`: the engine's render systems against a real device, read back to pixels.
        golden: *std.Build.Module,
        /// `tests/rendering/imgui.zig`: the ImGui renderer the same way.
        imgui_golden: *std.Build.Module,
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
    // Published, so a project's editor reaches it through the engine's builder as it reaches the rest.
    const registry = b.addModule("registry_ops", .{
        .root_source_file = b.path("src/tools/asset_registry/ops.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{asset_import},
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
        .imports = &.{ core_import, config_import },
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
    // rotated, and rotated-and-trimmed. It used to be the sandbox's own atlas, so expectations and
    // what rendered could not drift apart — but the sandbox atlas is now a legible set of shapes with
    // nothing rotated or trimmed, which would have left the rotation and trim conventions untested.
    // Coverage of those wins, since they are the conventions this engine *picks* rather than reads.
    // Only the layout is needed: the tests parse it and synthesise a page handle, never loading
    // pixels, so there is no PNG beside it and no registry entry.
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

        // The pipeline's fixtures, built at configure time by the real pipeline — what an app's install
        // does — and handed to the test as paths. The fixtures were the sandbox's once: two textures and
        // two shaders nothing loaded, kept in a sample game so the build had something to compile.
        const fixture_registry = "tests/assets/registry.json";
        const fixture_artifacts = asset_pipeline.createArtifacts(b, shader_compiler, asset_baker, fixture_registry, optimize);
        const fixture_options = b.addOptions();
        fixture_options.addOptionPathDirectory("artifact_root", fixture_artifacts);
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
        break :tests .{
            .runtime = runtime_tests,
            .asset_pipeline = asset_pipeline_tests,
            .asset_set = asset_set_tests,
            .bench_physics = bench_physics,
            .gpu = .{
                .vulkan = vulkan_api,
                .golden = golden_tests,
                .imgui_golden = imgui_golden_tests,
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
        .registry_ops = registry_tool.ops,
        .registry = registry,
        .math = math,
        .tests = tests,
    };
}

/// Everything that touches `registry.json`, plus the two generators that need an asset's uuid.
///
/// Driven through `zig build asset-reg -- …`, which is the ecosystem-normal shape for a dev tool
/// (`npm run x -- args`, `cargo run --bin x -- args`, `./gradlew x`) and the only established one in
/// Zig, since build steps are the sole entry point the toolchain offers. It is installed too, so it
/// can be run directly — `ops.resolveRegistryPath` finds the registry without a flag.
///
/// `ops` is a separate module rather than a plain file for two reasons that survive having one front
/// end: it holds the write path and the IO, so `main.zig` is argument parsing and nothing else, and
/// it needs its own test step — a module's tests are not collected by a root that merely imports it,
/// which passes silently if you miss it.
///
/// Host-targeted for the same reason as the shader compiler: it runs *during* the build, so
/// building it for the app's target breaks every cross-compile. Installed for the same reason too
/// — `Dependency.artifact` only searches install steps, which is what makes `Tools.get` work. Its
/// `asset` and `clap` are the host instances every build tool shares (`createHostModules`).
fn createAssetRegistry(b: *std.Build, optimize: std.builtin.OptimizeMode, host: HostModules) struct {
    tool: *std.Build.Step.Compile,
    ops: *std.Build.Module,
} {
    const asset_import = std.Build.Module.Import{ .name = "asset", .module = host.asset };

    const ops = b.createModule(.{
        .root_source_file = b.path("src/tools/asset_registry/ops.zig"),
        .target = b.graph.host,
        .optimize = optimize,
        .imports = &.{asset_import},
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

/// What the build tools import, built for the host.
///
/// **Private host-targeted instances of `asset`, `utils`, `clap` and `zigimg`**, built here with
/// `b.createModule` — never a second `b.addModule("asset", …)`, which would overwrite the public
/// entry a downstream consumer resolves. A `Module` carries its own `resolved_target` and emits a
/// per-module `-target`, and **nothing checks that an imported module's target matches the
/// compilation's root**: handing a host tool the app-targeted `asset` module does not fail, it
/// miscompiles quietly (LLVM "not a recognized processor/feature" warnings, wrong codegen). It only
/// bites on a real cross-compile, because a native `standardTargetOptions` query emits nothing.
/// Untargeted modules would inherit correctly, but `addTest` panics on a root module without a
/// target and `asset`/`utils` both have test steps — so the public pair keeps `.target` and these
/// get their own.
const HostModules = struct {
    asset: *std.Build.Module,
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
/// target, the mode and every file under `src/`. **Run on every build**, since its inputs are a source
/// tree no step can list — a directory argument hashes only its path — and cheap: a hash of a few
/// megabytes. Its output is the same bytes while nothing changed, so what imports it is not rebuilt.
fn makeFingerprint(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) std.Build.LazyPath {
    const tool = b.addExecutable(.{
        .name = "fingerprint",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/tools/fingerprint/main.zig"),
            .target = b.graph.host,
            .optimize = optimize,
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

/// `Renderer2D`'s passes (`src/engine/renderer2d/`) `@embedFile` these, so they are part of the `egg-9` module
/// rather than an app-level concern.
fn attachInternalShaders(
    b: *std.Build,
    engine: *std.Build.Module,
    shader_compiler: *std.Build.Step.Compile,
    optimize: std.builtin.OptimizeMode,
) void {
    // `bindless.glsl`, the global tables' declaration, lives beside the interface it describes;
    // `color.glsl`, the encodings the renderer's shaders share, beside them.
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
/// **ImGui comes from `dear_imgui_zig`**, which compiles it from source and generates Zig bindings
/// from dear_bindings' metadata: Zig names, typed enums and packed-struct flags, methods on the
/// structs. It replaced cimgui plus translate-c, which needed imgui and cimgui pinned in lockstep, a
/// staging directory in the layout cimgui expected, and a fixup tool for translate-c's opaque-type
/// demotions — all of which the package does for us.
///
/// Engine-owned, so it is resolved against this builder and a consumer reaches it as
/// `dep.module("imgui_integration")`.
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
    const dear_imgui_dep = b.dependency("dear_imgui_zig", .{ .target = target, .optimize = optimize });
    const dear_imgui = dear_imgui_dep.module("dear_imgui");

    const integration = b.addModule("imgui_integration", .{
        .root_source_file = b.path("src/imgui/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ engine_import, core_import, math_import, utils_import, .{ .name = "dear_imgui", .module = dear_imgui } },
    });
    const engine_includes = [_]std.Build.LazyPath{b.path("src/core/gpu")};
    integration.addAnonymousImport("imgui_vert_shader", .{
        .root_source_file = shaders.compileShader(b, shader_compiler, optimize, b.path("src/imgui/gui/shaders/imgui.vert"), .vertex, "imgui.vert.spv", &engine_includes),
    });
    integration.addAnonymousImport("imgui_frag_shader", .{
        .root_source_file = shaders.compileShader(b, shader_compiler, optimize, b.path("src/imgui/gui/shaders/imgui.frag"), .fragment, "imgui.frag.spv", &engine_includes),
    });
    integration.linkLibrary(createImGuizmo(b, target, optimize, dear_imgui_dep));
    return integration;
}

/// ImGuizmo — transform gizmos drawn with ImGui — plus the C shim `src/imgui/gizmo/gizmo.zig` calls.
///
/// **Compiled against dear_imgui_zig's own ImGui, with its exact flags.** ImGuizmo includes `imgui.h`
/// and `imgui_internal.h` and reads ImGui's structs directly, so it must see the same configuration
/// — `IMGUI_USER_CONFIG`, `IMGUI_DISABLE_OBSOLETE_FUNCTIONS`, `IMGUI_USE_WCHAR32` — or the layouts
/// disagree and it reads garbage with no error. Linking the `dear_imgui` artifact brings its installed
/// headers; the flags come from the package's `build.zig`, the one definition. ImGuizmo has no
/// `build.zig` of its own, so it is a plain source package pinned by commit (MIT licence).
fn createImGuizmo(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    dear_imgui_dep: *std.Build.Dependency,
) *std.Build.Step.Compile {
    const upstream = b.dependency("imguizmo", .{});
    const flags = @import("dear_imgui_zig").flags;
    const library = b.addLibrary(.{
        .name = "imguizmo",
        .root_module = b.createModule(.{
            .target = target,
            // As dear_imgui_zig builds ImGui: C++ in debug is slow and its own asserts are what matter.
            .optimize = if (optimize == .debug) .safe else optimize,
            .link_libc = true,
        }),
    });
    library.root_module.linkLibrary(dear_imgui_dep.artifact("dear_imgui"));
    library.root_module.addIncludePath(upstream.path("src"));
    library.root_module.addCSourceFile(.{ .file = upstream.path("src/ImGuizmo.cpp"), .flags = flags });
    library.root_module.addCSourceFile(.{ .file = b.path("src/imgui/gizmo/shim.cpp"), .flags = flags });
    return library;
}

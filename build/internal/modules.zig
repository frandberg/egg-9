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
    asset: *std.Build.Module,
    utils: *std.Build.Module,
    core: *std.Build.Module,
    shader_compiler: *std.Build.Step.Compile,
    asset_tool: *std.Build.Step.Compile,
    /// The registry operations `asset_tool` writes through. Exported only so `build.zig` can give
    /// it a test step: a module's tests are not collected by a root that merely imports it, so
    /// `asset_tool`'s step does not cover this one.
    asset_ops: *std.Build.Module,
    /// Exported only so `build.zig` can give it a test step — `Transform.zig`'s test was being
    /// collected by nothing, which is the hazard the comment on `addTests` warns about.
    math: *std.Build.Module,
    /// Roots for the two device-backed test steps. Built here because only `createModules` holds the
    /// `vulkan`/`vma`/`glfw` imports they need, and both must link GLFW explicitly — see
    /// `src/vulkan/CLAUDE.md` for why a headless test links a library it never calls.
    /// `src/runtime/AssetManager/` under its own module instance, so its headless tests can run: the
    /// real `runtime` module is a per-app template that needs `install_options` and an `app`, neither
    /// of which a test has. Covers what works without a GPU — scenes, shaders, the manifest.
    asset_manager_tests: *std.Build.Module,
    /// Dear ImGui on the engine — `src/imgui/`, with cimgui compiled in. What the editor builds its
    /// UI on; any app can import it.
    imgui: *std.Build.Module,
    gpu_tests: struct {
        /// `src/vulkan/` under its own module instance, so the GLFW link does not ride on the
        /// `vulkan_api` module every app imports.
        vulkan: *std.Build.Module,
        /// `tests/rendering/golden.zig`: the engine's render systems against a real device, read back to pixels.
        golden: *std.Build.Module,
        /// `tests/rendering/imgui.zig`: the ImGui renderer the same way.
        imgui_golden: *std.Build.Module,
    },
};

pub fn createModules(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) Modules {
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
    // reaches `Registry`/`Manifest` through `asset_tool` below.
    const assets = b.addModule("asset", .{
        .root_source_file = b.path("src/assets/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{utils_import},
    });
    const asset_import = std.Build.Module.Import{ .name = "asset", .module = assets };

    const asset_tools = createAssetTool(b, optimize);
    b.installArtifact(asset_tools.tool);

    // `core` needs `asset` only for the handle types on the `Assets` interface.
    const core = b.addModule("core", .{
        .root_source_file = b.path("src/core/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ math_import, utils_import, config_import, asset_import },
    });
    const core_import = std.Build.Module.Import{ .name = "core", .module = core };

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
        .imports = &.{ vk_import, vma_import, zglfw_import, core_import, math_import, utils_import, config_import },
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

    // `asset` for the manifest/handle types, `zigimg` for `AssetManager/ImageLoader.zig`.
    //
    // A *template*, not a module anything is built from: `App.create` resolves it by name through
    // `engine_builder.modules.get("runtime")` — the path a downstream consumer has too — and clones
    // it per app, so binding `"app"` cannot leak between two apps in one graph.
    _ = b.addModule("runtime", .{
        .root_source_file = b.path("src/runtime/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ engine_import, vulkan_api_import, glfw_api_import, core_import, math_import, utils_import, asset_import, zigimg_import },
    });

    // `window_system_integration.zig` imports `glfw` unconditionally, and the zglfw *module* carries no
    // linkage — so a test that never opens a window still needs the library, or it fails to link the
    // moment it reaches the wsi path.
    const vulkan_tests = b.createModule(.{
        .root_source_file = b.path("src/vulkan/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ vk_import, vma_import, zglfw_import, core_import, math_import, utils_import, config_import },
    });
    vulkan_tests.linkLibrary(glfw_lib);

    const golden_tests = b.createModule(.{
        .root_source_file = b.path("tests/rendering/golden.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ engine_import, vulkan_api_import, core_import, math_import, zigimg_import },
    });
    golden_tests.linkLibrary(glfw_lib);

    const asset_manager_tests = b.createModule(.{
        .root_source_file = b.path("src/runtime/AssetManager/Manager.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ core_import, asset_import, math_import, zigimg_import, engine_import },
    });

    const imgui = createImgui(b, target, optimize, engine_import, core_import, math_import, utils_import, shader_compiler);

    const imgui_golden_tests = b.createModule(.{
        .root_source_file = b.path("tests/rendering/imgui.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ engine_import, vulkan_api_import, zigimg_import, .{ .name = "imgui_integration", .module = imgui } },
    });
    imgui_golden_tests.linkLibrary(glfw_lib);

    return .{
        .engine = engine,
        .asset_manager_tests = asset_manager_tests,
        .imgui = imgui,
        .asset = assets,
        .utils = utils,
        .core = core,
        .shader_compiler = shader_compiler,
        .asset_tool = asset_tools.tool,
        .asset_ops = asset_tools.ops,
        .math = math,
        .gpu_tests = .{
            .vulkan = vulkan_tests,
            .golden = golden_tests,
            .imgui_golden = imgui_golden_tests,
        },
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
/// **Its `asset`, `utils` and `clap` are private host-targeted instances**, built here with
/// `b.createModule` — never a second `b.addModule("asset", …)`, which would overwrite the public
/// entry a downstream consumer resolves. A `Module` carries its own `resolved_target` and emits a
/// per-module `-target`, and **nothing checks that an imported module's target matches the
/// compilation's root**: handing a host tool the app-targeted `asset` module does not fail, it
/// miscompiles quietly (LLVM "not a recognized processor/feature" warnings, wrong codegen). It only
/// bites on a real cross-compile, because a native `standardTargetOptions` query emits nothing.
/// Untargeted modules would inherit correctly, but `addTest` panics on a root module without a
/// target and `asset`/`utils` both have test steps — so the public pair keeps `.target` and these
/// get their own.
///
/// Host-targeted for the same reason as the shader compiler: it runs *during* the build, so
/// building it for the app's target breaks every cross-compile. Installed for the same reason too
/// — `Dependency.artifact` only searches install steps, which is what makes `Tools.get` work.
fn createAssetTool(b: *std.Build, optimize: std.builtin.OptimizeMode) struct {
    tool: *std.Build.Step.Compile,
    ops: *std.Build.Module,
} {
    // Argument parsing. A host-tool dependency only — nothing at runtime uses it.
    const clap = b.dependency("clap", .{
        .target = b.graph.host,
        .optimize = optimize,
    }).module("clap");

    const host_utils = b.createModule(.{
        .root_source_file = b.path("src/utils/root.zig"),
        .target = b.graph.host,
        .optimize = optimize,
    });
    const host_asset = b.createModule(.{
        .root_source_file = b.path("src/assets/root.zig"),
        .target = b.graph.host,
        .optimize = optimize,
        .imports = &.{.{ .name = "utils", .module = host_utils }},
    });
    const asset_import = std.Build.Module.Import{ .name = "asset", .module = host_asset };

    const ops = b.createModule(.{
        .root_source_file = b.path("src/tools/asset_tool/ops.zig"),
        .target = b.graph.host,
        .optimize = optimize,
        .imports = &.{asset_import},
    });

    return .{
        .ops = ops,
        .tool = b.addExecutable(.{
            .name = asset_pipeline.artifact_names.asset_tool,
            .root_module = b.createModule(.{
                .root_source_file = b.path("src/tools/asset_tool/main.zig"),
                .target = b.graph.host,
                .optimize = optimize,
                .imports = &.{
                    asset_import,
                    .{ .name = "asset_ops", .module = ops },
                    .{ .name = "clap", .module = clap },
                },
            }),
        }),
    };
}

/// `BatchRenderer` and `FullscreenPass` `@embedFile` these, so they are part of the `egg-9` module
/// rather than an app-level concern.
fn attachInternalShaders(
    b: *std.Build,
    engine: *std.Build.Module,
    shader_compiler: *std.Build.Step.Compile,
    optimize: std.builtin.OptimizeMode,
) void {
    engine.addAnonymousImport("batch_vert_shader", .{
        .root_source_file = shaders.compileShader(b, shader_compiler, optimize, b.path("src/engine/rendering/shaders/batch.vert"), .vertex, "batch.vert.spv"),
    });
    engine.addAnonymousImport("batch_frag_shader", .{
        .root_source_file = shaders.compileShader(b, shader_compiler, optimize, b.path("src/engine/rendering/shaders/batch.frag"), .fragment, "batch.frag.spv"),
    });
    engine.addAnonymousImport("fullscreen_vert_shader", .{
        .root_source_file = shaders.compileShader(b, shader_compiler, optimize, b.path("src/engine/rendering/shaders/fullscreen.vert"), .vertex, "fullscreen.vert.spv"),
    });
    engine.addAnonymousImport("fullscreen_frag_shader", .{
        .root_source_file = shaders.compileShader(b, shader_compiler, optimize, b.path("src/engine/rendering/shaders/fullscreen.frag"), .fragment, "fullscreen.frag.spv"),
    });
}

/// Dear ImGui (through cimgui's C API) and the engine's integration of it, as the public
/// `imgui_integration` module.
///
/// **Compiled from source**, like glslang and VMA, so nothing has to be installed. cimgui's generated
/// `cimgui.cpp` includes `./imgui/imgui.h`, but upstream keeps imgui as a git submodule that a
/// package fetch does not follow — so imgui is its own pinned dependency, and the two are staged into
/// one directory in the layout `cimgui.cpp` expects. The pins must move together: cimgui's tag names
/// the imgui version it was generated from (`1.92.9bdock` ↔ `v1.92.9b-docking`).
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
    const imgui_source = b.dependency("imgui", .{}).path(".");
    const cimgui_source = b.dependency("cimgui", .{}).path(".");

    const staged = b.addWriteFiles();
    _ = staged.addCopyDirectory(imgui_source, "imgui", .{ .include_extensions = &.{ ".h", ".cpp" }, .exclude_extensions = &.{} });
    _ = staged.addCopyFile(cimgui_source.path(b, "cimgui.cpp"), "cimgui.cpp");
    const header = staged.addCopyFile(cimgui_source.path(b, "cimgui.h"), "cimgui.h");
    const root = staged.getDirectory();

    const library = b.addLibrary(.{
        .name = "cimgui",
        .linkage = .static,
        .root_module = b.createModule(.{
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .link_libcpp = true,
        }),
    });
    library.root_module.addCSourceFiles(.{
        .root = root,
        .files = &.{
            "cimgui.cpp",
            "imgui/imgui.cpp",
            "imgui/imgui_draw.cpp",
            "imgui/imgui_tables.cpp",
            "imgui/imgui_widgets.cpp",
            // The demo window is ImGui's living reference for every widget; an editor wants it to
            // hand, and it costs nothing unless `igShowDemoWindow` is called.
            "imgui/imgui_demo.cpp",
        },
        .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" },
    });
    library.root_module.addIncludePath(root);

    // `CIMGUI_DEFINE_ENUMS_AND_STRUCTS` is what makes the header declare the structs' fields rather
    // than leave them opaque — the integration reads `ImDrawData` and `ImTextureData` directly.
    const translate = b.addTranslateC(.{ .root_source_file = header, .target = target, .optimize = optimize });
    translate.defineCMacro("CIMGUI_DEFINE_ENUMS_AND_STRUCTS", null);
    // translate-c demotes ImGui's internal bitfield structs to opaque after pointers to them have
    // already been emitted as `[*c]T`, which Zig rejects. The fixup rewrites those to `?*T` — see
    // its header. Host-targeted: it runs during the build.
    const fixup = b.addRunArtifact(b.addExecutable(.{
        .name = "opaque_pointer_fixup",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/tools/opaque_pointer_fixup/main.zig"),
            .target = b.graph.host,
            .optimize = .Debug,
        }),
    }));
    fixup.addFileArg(translate.getOutput());
    const cimgui = b.createModule(.{
        .root_source_file = fixup.addOutputFileArg("cimgui.zig"),
        .target = target,
        .optimize = optimize,
    });
    cimgui.linkLibrary(library);

    const integration = b.addModule("imgui_integration", .{
        .root_source_file = b.path("src/imgui/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ engine_import, core_import, math_import, utils_import, .{ .name = "cimgui", .module = cimgui } },
    });
    integration.addAnonymousImport("imgui_vert_shader", .{
        .root_source_file = shaders.compileShader(b, shader_compiler, optimize, b.path("src/imgui/shaders/imgui.vert"), .vertex, "imgui.vert.spv"),
    });
    integration.addAnonymousImport("imgui_frag_shader", .{
        .root_source_file = shaders.compileShader(b, shader_compiler, optimize, b.path("src/imgui/shaders/imgui.frag"), .fragment, "imgui.frag.spv"),
    });
    return integration;
}

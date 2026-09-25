const std = @import("std");
const shaders = @import("shaders.zig");

/// The engine's build products: the modules an app links against, plus the shader compiler that
/// both the engine's own shaders and an app's asset pipeline go through.
///
/// Only what has a reader — add a module back here when something needs it.
pub const Modules = struct {
    engine: *std.Build.Module,
    asset: *std.Build.Module,
    core: *std.Build.Module,
    runtime: *std.Build.Module,
    shader_compiler: *std.Build.Step.Compile,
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

    // No imports, deliberately. `asset` is pure `std`, which is what lets `build/assets.zig`
    // `@import` it by relative path and share the registry/manifest code with the build graph
    // instead of re-implementing it. Adding an import here breaks that — code needing an external
    // compiler spawns it as a subprocess instead (see `build/shaders.zig`).
    const assets = b.addModule("asset", .{
        .root_source_file = b.path("src/assets/root.zig"),
        .target = target,
    });
    const asset_import = std.Build.Module.Import{ .name = "asset", .module = assets };

    // `core` needs `asset` only for the handle types on the `Assets` interface.
    const core = b.addModule("core", .{
        .root_source_file = b.path("src/core/root.zig"),
        .target = target,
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
    }).artifact("mr_glsl");
    // Installed so downstream consumers can reach it: `std.Build.Dependency.artifact` only searches
    // a dependency's *install* steps, so an artifact that is never installed is invisible to them.
    // That is what lets `assets.Tools.get(dep)` work. It has no runtime role otherwise.
    b.installArtifact(shader_compiler);

    const engine = b.addModule("egg-9", .{
        .root_source_file = b.path("src/engine/root.zig"),
        .target = target,
        .imports = &.{ asset_import, core_import, math_import, utils_import },
    });
    // Attached here, not by the caller: `egg-9` does not compile without them, so handing it out
    // before they exist would hand out a broken module.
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
    glfw_api.linkLibrary(zglfw_dep.artifact("glfw"));
    const glfw_api_import = std.Build.Module.Import{ .name = "glfw_api", .module = glfw_api };

    // `asset` for the manifest/handle types, `zigimg` for `AssetManager/ImageLoader.zig`.
    const runtime = b.addModule("runtime", .{
        .root_source_file = b.path("src/runtime/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ engine_import, vulkan_api_import, glfw_api_import, core_import, math_import, utils_import, asset_import, zigimg_import },
    });

    return .{
        .engine = engine,
        .asset = assets,
        .runtime = runtime,
        .core = core,
        .shader_compiler = shader_compiler,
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

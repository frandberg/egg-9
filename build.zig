const std = @import("std");
const app_build = @import("build/app.zig");
const install = @import("build/install.zig");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const sandbox_dist_install = b.option(bool, "dist", "installs sandbox as dist") orelse false;
    const sandbox_portable_install = b.option(bool, "portable", "installs sandbox as a portable/bundled app; false installs a plain dev build that resolves the Vulkan loader via $VULKAN_SDK") orelse false;

    const modules = createEngineModules(b, target, optimize);

    const mr_glsl = b.dependency("mr_glsl", .{
        .target = target,
        .optimize = optimize,
    });
    compileInternalShaders(b, modules.engine, mr_glsl, optimize);

    const asset_manifest_exe = createAssetManifestTool(b, modules.asset_manifest_tool);
    createSanboxApp(b, target, optimize, modules, asset_manifest_exe, sandbox_portable_install, sandbox_dist_install);
}

fn createEngineModules(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) Modules {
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

    const core = b.addModule("core", .{
        .root_source_file = b.path("src/core/root.zig"),
        .target = target,
        .imports = &.{ math_import, utils_import, config_import },
    });
    const core_import = std.Build.Module.Import{ .name = "core", .module = core };

    const asset = b.addModule("asset", .{
        .root_source_file = b.path("src/engine/asset/root.zig"),
        .target = target,
        .imports = &.{ core_import, math_import, utils_import, zigimg_import },
    });
    const asset_import = std.Build.Module.Import{ .name = "asset", .module = asset };

    const engine = b.addModule("egg-9", .{
        .root_source_file = b.path("src/engine/root.zig"),
        .target = target,
        .imports = &.{ asset_import, core_import, math_import, utils_import },
    });
    const engine_import = std.Build.Module.Import{ .name = "egg-9", .module = engine };

    //vulkan
    const vk_registry = b.dependency("vulkan_headers", .{}).path("registry/vk.xml");
    const vk_dep = b.dependency("vulkan", .{
        .target = target,
        .optimize = optimize,
        .registry = vk_registry,
    });
    const vk_import = std.Build.Module.Import{ .name = "vulkan", .module = vk_dep.module("vulkan-zig") };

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
        .imports = &.{ vk_import, zglfw_import, core_import, math_import, utils_import, config_import },
    });
    const glfw_api = b.addModule("glfw_api", .{
        .root_source_file = b.path("src/glfw/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ zglfw_import, utils_import, math_import, core_import },
    });
    glfw_api.linkLibrary(zglfw_dep.artifact("glfw"));

    const sandbox = b.addModule("sandbox", .{
        .root_source_file = b.path("sandbox/src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ engine_import, math_import, utils_import },
    });

    const asset_manifest_tool = b.addModule("asset_manifest_tool", .{
        .root_source_file = b.path("src/tools/asset_manifest/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{asset_import},
    });

    return .{
        .engine = engine,
        .asset = asset,
        .core = core,
        .vulkan_api = vulkan_api,
        .glfw_api = glfw_api,
        .sandbox = sandbox,
        .math = math,
        .utils = utils,
        .asset_manifest_tool = asset_manifest_tool,
    };
}

fn createAssetManifestTool(b: *std.Build, module: *std.Build.Module) *std.Build.Step.Compile {
    const asset_manifest_exe = b.addExecutable(.{
        .name = "AssetManifest",
        .root_module = module,
    });
    b.installArtifact(asset_manifest_exe);

    const asset_manifest_step = b.step("asset-manifest", "Generate an asset manifest from a folder");
    const run_cmd = b.addRunArtifact(asset_manifest_exe);
    asset_manifest_step.dependOn(&run_cmd.step);

    if (b.args) |args| {
        run_cmd.addArgs(args);
    }

    return asset_manifest_exe;
}

fn createSanboxApp(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    modules: Modules,
    asset_manifest_exe: *std.Build.Step.Compile,
    portable_install: bool,
    dist_install: bool,
) void {
    const sandbox_exe = app_build.createApp(.{
        .b = b,
        .target = target,
        .optimize = optimize,
        .name = "Sandbox",
        .app_module = modules.sandbox,
        .imports = .{
            .core = modules.core,
            .vulkan_api = modules.vulkan_api,
            .glfw_api = modules.glfw_api,
            .utils = modules.utils,
        },
    });

    const mr_glsl = b.dependency("mr_glsl", .{
        .target = target,
        .optimize = optimize,
    });

    const vertex_shader = compileGlslShader(b, mr_glsl, optimize, "sandbox/assets/shaders/triangle.vert", "triangle.vert.spv");
    const fragment_shader = compileGlslShader(b, mr_glsl, optimize, "sandbox/assets/shaders/triangle.frag", "triangle.frag.spv");

    const generate_sandbox_manifest = b.addRunArtifact(asset_manifest_exe);
    generate_sandbox_manifest.addArgs(&.{ "sandbox/assets", "sandbox/assets/registry.txt" });

    const assets = b.allocator.create([4]install.Asset) catch @panic("OOM");
    assets.* = .{
        .{ .source = vertex_shader, .dest_rel_path = "shaders/triangle.vert.spv" },
        .{ .source = fragment_shader, .dest_rel_path = "shaders/triangle.frag.spv" },
        .{ .source = b.path("sandbox/assets/textures/test_texture.png"), .dest_rel_path = "textures/test_texture.png" },
        .{ .source = b.path("sandbox/assets/registry.txt"), .dest_rel_path = "assets/registry.txt", .step_dep = &generate_sandbox_manifest.step },
    };

    const install_info = install.InstallInfo{
        .b = b,
        .target = target,
        .exe = sandbox_exe,
        .app_name = "Sandbox",
        .assets = assets,
        .gfx_backend = .vulkan,
    };

    const install_result = if (portable_install)
        install.addInstallPortableApp(install_info, dist_install, .{ .generated = .{
            .bundle_identifier = "dev.frandberg.egg-9.sandbox",
            .bundle_name = "Sandbox",
        } })
    else
        install.addInstallApp(install_info);
    b.getInstallStep().dependOn(install_result.step);

    const sandbox_options = b.addOptions();
    sandbox_options.addOptionPath("asset_dir", install_result.asset_dir);
    modules.sandbox.addOptions("sandbox_options", sandbox_options);

    const run_step = b.step("sandbox", "Run the sandbox app");

    const run_cmd = b.addRunArtifact(sandbox_exe);
    run_step.dependOn(&run_cmd.step);

    run_cmd.step.dependOn(install_result.step);

    if (b.args) |args| {
        run_cmd.addArgs(args);
    }
}

fn compileInternalShaders(b: *std.Build, engine_module: *std.Build.Module, mr_glsl: *std.Build.Dependency, optimize: std.builtin.OptimizeMode) void {
    engine_module.addAnonymousImport("batch_vert_shader", .{
        .root_source_file = compileGlslShader(b, mr_glsl, optimize, "src/engine/batch_renderer/shaders/batch.vert", "batch.vert.spv"),
    });
    engine_module.addAnonymousImport("batch_frag_shader", .{
        .root_source_file = compileGlslShader(b, mr_glsl, optimize, "src/engine/batch_renderer/shaders/batch.frag", "batch.frag.spv"),
    });
}

fn compileGlslShader(
    b: *std.Build,
    mr_glsl: *std.Build.Dependency,
    optimize: std.builtin.OptimizeMode,
    source_path: []const u8,
    output_name: []const u8,
) std.Build.LazyPath {
    const mr_glsl_exe = mr_glsl.artifact("mr_glsl");
    const compile_shader = b.addRunArtifact(mr_glsl_exe);
    compile_shader.addArgs(&.{ "--target", "Vulkan-1.3" });

    switch (optimize) {
        .Debug => compile_shader.addArg("--debug"),
        .ReleaseSafe, .ReleaseFast => compile_shader.addArg("--optimize-perf"),
        .ReleaseSmall => compile_shader.addArgs(&.{ "--optimize-perf", "--optimize-size" }),
    }

    compile_shader.addFileArg(b.path(source_path));
    return compile_shader.addOutputFileArg(output_name);
}

const Modules = struct {
    engine: *std.Build.Module,
    asset: *std.Build.Module,
    core: *std.Build.Module,
    vulkan_api: *std.Build.Module,
    glfw_api: *std.Build.Module,
    sandbox: *std.Build.Module,
    math: *std.Build.Module,
    utils: *std.Build.Module,
    asset_manifest_tool: *std.Build.Module,
};

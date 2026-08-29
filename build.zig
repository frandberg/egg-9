const std = @import("std");
const macos_build = @import("build/macos.zig");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const modules = createEngineModules(b, target, optimize);

    const mr_glsl = b.dependency("mr_glsl", .{
        .target = target,
        .optimize = optimize,
    });
    compileInternalShaders(b, modules.engine, mr_glsl, optimize);

    const asset_manifest_exe = createAssetManifestTool(b, modules.asset_manifest_tool);
    createSanboxApp(b, target, optimize, modules.sandbox, asset_manifest_exe, modules.macos_vulkan_runtime);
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

    const zigimg_dep = b.dependency("zigimg", .{
        .target = target,
        .optimize = optimize,
    });
    const zigimg_import = std.Build.Module.Import{ .name = "zigimg", .module = zigimg_dep.module("zigimg") };

    const core = b.addModule("core", .{
        .root_source_file = b.path("src/core/root.zig"),
        .target = target,
        .imports = &.{ math_import, utils_import },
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

    const macos_vulkan_runtime: ?macos_build.VulkanRuntime = if (target.result.os.tag == .macos)
        macos_build.configureVulkan(b, target, optimize)
    else
        null;

    //vulkan
    const vk_registry = b.dependency("vulkan_headers", .{}).path("registry/vk.xml");
    const vk_dep = b.dependency("vulkan", .{
        .target = target,
        .optimize = optimize,
        .registry = vk_registry,
    });
    const vk_import = std.Build.Module.Import{ .name = "vulkan", .module = vk_dep.module("vulkan-zig") };
    const vulkan_api = b.addModule("vulkan_api", .{
        .root_source_file = b.path("src/vulkan/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ vk_import, core_import, math_import, utils_import },
    });
    if (macos_vulkan_runtime) |vulkan_runtime| {
        vulkan_runtime.addOptionsImport(vulkan_api);
        vulkan_runtime.link(vulkan_api);
    } else {
        vulkan_api.linkSystemLibrary("vulkan", .{});
    }
    const vulkan_api_import = std.Build.Module.Import{ .name = "vulkan_api", .module = vulkan_api };

    //glfw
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
        .imports = &.{ zglfw_import, utils_import, math_import, core_import, vulkan_api_import, vk_import },
    });
    const glfw_api_import = std.Build.Module.Import{ .name = "glfw_api", .module = glfw_api };
    glfw_api.linkLibrary(zglfw_dep.artifact("glfw"));

    const runtime = b.addModule("runtime", .{
        .root_source_file = b.path("src/runtime/runtime.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ vulkan_api_import, glfw_api_import, core_import, utils_import },
    });
    const runtime_import = std.Build.Module.Import{ .name = "runtime", .module = runtime };

    const sandbox = b.addModule("sandbox", .{
        .root_source_file = b.path("sandbox/src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ runtime_import, engine_import, math_import, utils_import },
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
        .runtime = runtime,
        .asset_manifest_tool = asset_manifest_tool,
        .macos_vulkan_runtime = macos_vulkan_runtime,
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
    module: *std.Build.Module,
    asset_manifest_exe: *std.Build.Step.Compile,
    macos_vulkan_runtime: ?macos_build.VulkanRuntime,
) void {
    const sandbox_exe = b.addExecutable(.{
        .name = "Sandbox",
        .root_module = module,
    });
    b.installArtifact(sandbox_exe);

    if (macos_vulkan_runtime) |vulkan_runtime| {
        vulkan_runtime.installFor(sandbox_exe);
    }

    const mr_glsl = b.dependency("mr_glsl", .{
        .target = target,
        .optimize = optimize,
    });

    const vertex_shader = compileGlslShader(b, mr_glsl, optimize, "sandbox/assets/shaders/triangle.vert", "triangle.vert.spv");
    const fragment_shader = compileGlslShader(b, mr_glsl, optimize, "sandbox/assets/shaders/triangle.frag", "triangle.frag.spv");

    const install_vertex_shader = b.addInstallBinFile(vertex_shader, "shaders/triangle.vert.spv");
    const install_fragment_shader = b.addInstallBinFile(fragment_shader, "shaders/triangle.frag.spv");
    const install_texture = b.addInstallBinFile(b.path("sandbox/assets/textures/test_texture.png"), "textures/test_texture.png");
    const install_asset_manifest = b.addInstallBinFile(b.path("sandbox/assets/registry.txt"), "assets/registry.txt");

    const generate_sandbox_manifest = b.addRunArtifact(asset_manifest_exe);
    generate_sandbox_manifest.addArgs(&.{ "sandbox/assets", "sandbox/assets/registry.txt" });

    b.getInstallStep().dependOn(&install_vertex_shader.step);
    b.getInstallStep().dependOn(&install_fragment_shader.step);
    b.getInstallStep().dependOn(&install_texture.step);
    install_asset_manifest.step.dependOn(&generate_sandbox_manifest.step);
    b.getInstallStep().dependOn(&install_asset_manifest.step);

    const run_step = b.step("sandbox", "Run the sandbox app");

    const run_cmd = b.addRunArtifact(sandbox_exe);
    run_step.dependOn(&run_cmd.step);

    if (macos_vulkan_runtime) |vulkan_runtime| {
        vulkan_runtime.configureRun(run_cmd);
    } else {
        run_cmd.step.dependOn(b.getInstallStep());
    }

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
    runtime: *std.Build.Module,
    asset_manifest_tool: *std.Build.Module,
    macos_vulkan_runtime: ?macos_build.VulkanRuntime,
};

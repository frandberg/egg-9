const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const app_mem_size = b.option(u64, "AppMemSize", "The size of the memory allocation for the application that the runtime makes") orelse 4 * 1024 * 1024 * 1024;

    const options = b.addOptions();
    options.addOption(u64, "app_mem_size", app_mem_size);

    const modules = createEngineModules(b, target, optimize);
    modules.runtime.addOptions("options", options);

    createSanboxApp(b, target, optimize, modules.sandbox);
}

fn createEngineModules(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) Modules {
    const math = b.addModule("math", .{
        .root_source_file = b.path("src/engine/math/root.zig"),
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

    const engine = b.addModule("engine", .{
        .root_source_file = b.path("src/engine/root.zig"),
        .target = target,
        .imports = &.{ math_import, utils_import },
    });
    const engine_import = std.Build.Module.Import{ .name = "engine", .module = engine };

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
        .imports = &.{ vk_import, engine_import, math_import, utils_import },
    });
    vulkan_api.linkSystemLibrary("vulkan", .{});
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
        .imports = &.{ zglfw_import, utils_import, math_import, engine_import, vulkan_api_import },
    });
    const glfw_api_import = std.Build.Module.Import{ .name = "glfw_api", .module = glfw_api };
    glfw_api.linkLibrary(zglfw_dep.artifact("glfw"));

    const runtime = b.createModule(.{
        .root_source_file = b.path("src/runtime/Runtime.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ vulkan_api_import, glfw_api_import, engine_import, utils_import },
    });
    const runtime_import = std.Build.Module.Import{ .name = "Runtime", .module = runtime };

    const sandbox = b.addModule("sandbox", .{
        .root_source_file = b.path("src/sandbox/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ runtime_import, engine_import, math_import, utils_import },
    });

    return .{
        .engine = engine,
        .vulkan_api = vulkan_api,
        .glfw_api = glfw_api,
        .sandbox = sandbox,
        .math = math,
        .utils = utils,
        .runtime = runtime,
    };
}

fn createSanboxApp(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, module: *std.Build.Module) void {
    const sandbox_exe = b.addExecutable(.{
        .name = "Sandbox",
        .root_module = module,
    });
    b.installArtifact(sandbox_exe);

    const mr_glsl = b.dependency("mr_glsl", .{
        .target = target,
        .optimize = optimize,
    });

    const vertex_shader = compileGlslShader(b, mr_glsl, optimize, "src/sandbox/shaders/triangle.vert", "triangle.vert.spv");
    const fragment_shader = compileGlslShader(b, mr_glsl, optimize, "src/sandbox/shaders/triangle.frag", "triangle.frag.spv");

    const install_vertex_shader = b.addInstallBinFile(vertex_shader, "shaders/triangle.vert.spv");
    const install_fragment_shader = b.addInstallBinFile(fragment_shader, "shaders/triangle.frag.spv");
    b.getInstallStep().dependOn(&install_vertex_shader.step);
    b.getInstallStep().dependOn(&install_fragment_shader.step);

    const run_step = b.step("sandbox", "Run the sandbox app");

    const run_cmd = b.addRunArtifact(sandbox_exe);
    run_step.dependOn(&run_cmd.step);

    run_cmd.step.dependOn(b.getInstallStep());

    if (b.args) |args| {
        run_cmd.addArgs(args);
    }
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
    vulkan_api: *std.Build.Module,
    glfw_api: *std.Build.Module,
    sandbox: *std.Build.Module,
    math: *std.Build.Module,
    utils: *std.Build.Module,
    runtime: *std.Build.Module,
};

const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const modules = createEngineModules(b, target, optimize);

    createSanboxApp(b, modules.sandbox);
}

fn createEngineModules(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) Modules {
    const math = b.addModule("math", .{
        .root_source_file = b.path("src/engine/math/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const math_import = std.Build.Module.Import{ .name = "math", .module = math };

    const utils = b.addModule("utils", .{
        .root_source_file = b.path("src/engine/utils/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const utils_import = std.Build.Module.Import{ .name = "utils", .module = utils };

    const graphics = b.addModule("graphics", .{
        .root_source_file = b.path("src/engine/graphics/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ math_import, utils_import },
    });
    const graphics_import = std.Build.Module.Import{ .name = "graphics", .module = graphics };

    const window_system = b.addModule("window_system", .{
        .root_source_file = b.path("src/engine/window_system/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ graphics_import, math_import, utils_import },
    });
    const window_system_import = std.Build.Module.Import{ .name = "window_system", .module = window_system };

    const engine = b.addModule("engine", .{
        .root_source_file = b.path("src/engine/root.zig"),
        .target = target,
        .imports = &.{ math_import, utils_import, graphics_import, window_system_import },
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
        .imports = &.{ vk_import, graphics_import, math_import, utils_import },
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
        .imports = &.{ zglfw_import, utils_import, math_import, window_system_import, vulkan_api_import, graphics_import },
    });
    const glfw_api_import = std.Build.Module.Import{ .name = "glfw_api", .module = glfw_api };
    glfw_api.linkLibrary(zglfw_dep.artifact("glfw"));

    const sandbox = b.addModule("sandbox", .{
        .root_source_file = b.path("src/sandbox/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ engine_import, vulkan_api_import, glfw_api_import, math_import, utils_import },
    });

    return .{
        .engine = engine,
        .vulkan_api = vulkan_api,
        .glfw_api = glfw_api,
        .sandbox = sandbox,
        .math = math,
        .utils = utils,
    };
}

fn createSanboxApp(b: *std.Build, module: *std.Build.Module) void {
    const sandbox_exe = b.addExecutable(.{
        .name = "Sandbox",
        .root_module = module,
    });
    b.installArtifact(sandbox_exe);

    const run_step = b.step("sandbox", "Run the sandbox app");

    const run_cmd = b.addRunArtifact(sandbox_exe);
    run_step.dependOn(&run_cmd.step);

    run_cmd.step.dependOn(b.getInstallStep());

    if (b.args) |args| {
        run_cmd.addArgs(args);
    }
}

const Modules = struct {
    engine: *std.Build.Module,
    vulkan_api: *std.Build.Module,
    glfw_api: *std.Build.Module,
    sandbox: *std.Build.Module,
    math: *std.Build.Module,
    utils: *std.Build.Module,
};

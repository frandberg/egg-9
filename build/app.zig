const std = @import("std");

pub const Imports = struct {
    core: *std.Build.Module,
    vulkan_api: *std.Build.Module,
    glfw_api: *std.Build.Module,
    utils: *std.Build.Module,
};

pub const CreateInfo = struct {
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    name: []const u8,
    app_module: *std.Build.Module,
    imports: Imports,
};

pub fn createApp(info: CreateInfo) *std.Build.Step.Compile {
    const imports = info.b.allocator.create([5]std.Build.Module.Import) catch @panic("OOM");
    imports.* = .{
        .{ .name = "app", .module = info.app_module },
        .{ .name = "core", .module = info.imports.core },
        .{ .name = "vulkan_api", .module = info.imports.vulkan_api },
        .{ .name = "glfw_api", .module = info.imports.glfw_api },
        .{ .name = "utils", .module = info.imports.utils },
    };

    const root_module = info.b.createModule(.{
        .root_source_file = info.b.path("src/runtime/main.zig"),
        .target = info.target,
        .optimize = info.optimize,
        .imports = imports,
    });

    return info.b.addExecutable(.{
        .name = info.name,
        .root_module = root_module,
    });
}

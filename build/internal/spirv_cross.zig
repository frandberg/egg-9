//! SPIRV-Cross's command line, built from its sources: the one converter from SPIR-V to the Metal
//! Shading Language, for the engine's committed shaders and a registry's (`shaders.zig`,
//! `build/CLAUDE.md`).

const std = @import("std");

/// The C++ sources the command line is built from: SPIRV-Cross's core, its GLSL backend (which every
/// other backend is built on), the MSL backend and the command line itself. Not the HLSL, C++ and
/// reflection backends nor the C API, which nothing here asks for and the command line reaches only
/// behind options never passed — their sources are listed only because `main.cpp` names them.
const sources = [_][]const u8{
    "main.cpp",
    "spirv_cfg.cpp",
    "spirv_cpp.cpp",
    "spirv_cross.cpp",
    "spirv_cross_parsed_ir.cpp",
    "spirv_cross_util.cpp",
    "spirv_glsl.cpp",
    "spirv_hlsl.cpp",
    "spirv_msl.cpp",
    "spirv_parser.cpp",
    "spirv_reflect.cpp",
};

/// SPIRV-Cross (Apache 2.0), a plain source package pinned by tag — the Vulkan SDK's of the glslang
/// `mr_glsl` builds — its command line built for `target` in `optimize`. Lazy, as `mr_glsl` is: only a
/// build that makes the tools fetches it (`modules.fetchToolPackages`).
pub fn createConverter(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Step.Compile {
    const upstream = b.lazyDependency("spirv_cross", .{}) orelse unreachable;
    const exe = b.addExecutable(.{
        .name = "spirv_cross",
        .root_module = b.createModule(.{
            .target = target,
            .optimize = optimize,
            .link_libcpp = true,
        }),
    });
    exe.root_module.addCSourceFiles(.{ .root = upstream.path("SPIRV-Cross-vulkan-sdk-1.4.309.0"), .files = &sources, .flags = &.{"-std=c++11"} });
    return exe;
}

const std = @import("std");

pub const Options = struct {
    unknown_functions: bool,
};

pub fn resolveOptions(b: *std.Build, target: std.Build.ResolvedTarget) Options {
    return .{
        .unknown_functions = b.option(
            bool,
            "vulkan-loader-unknown-functions",
            "Enable Vulkan loader assembly trampolines for unknown physical-device/device extension functions",
        ) orelse supportsUnknownFunctions(b, target),
    };
}

pub fn addVulkanLoader(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    options: Options,
) *std.Build.Step.Compile {
    switch (target.result.os.tag) {
        .macos => {},
        else => @panic("source-built Vulkan loader is currently wired only for macOS"),
    }

    const vulkan_loader = b.dependency("vulkan_loader", .{});
    const vulkan_headers = b.dependency("vulkan_loader_headers", .{});
    const loader = b.addLibrary(.{
        .name = "vulkan",
        .linkage = .dynamic,
        .root_module = b.createModule(.{
            .target = target,
            .optimize = optimize,
        }),
    });

    loader.install_name = "@rpath/libvulkan.dylib";
    loader.root_module.link_libc = true;
    loader.root_module.addIncludePath(vulkan_loader.path("loader"));
    loader.root_module.addIncludePath(vulkan_loader.path("loader/generated"));
    loader.root_module.addIncludePath(vulkan_headers.path("include"));

    addCommonOptions(loader, optimize);
    addPlatformOptions(loader, target);

    if (options.unknown_functions and !supportsUnknownFunctions(b, target)) {
        @panic("Vulkan loader unknown function trampolines require a native macOS arm64 or x86_64 target");
    }
    if (options.unknown_functions) {
        addUnknownFunctionSupport(b, loader, target, optimize, vulkan_loader, vulkan_headers.path("include"));
    }

    loader.root_module.addCSourceFiles(.{
        .root = vulkan_loader.path("loader"),
        .files = &normalLoaderSources,
        .flags = &cFlags,
    });

    loader.root_module.linkFramework("CoreFoundation", .{});

    return loader;
}

pub fn supportsUnknownFunctions(b: *std.Build, target: std.Build.ResolvedTarget) bool {
    if (target.result.os.tag != .macos) return false;
    if (target.result.os.tag != b.graph.host.result.os.tag) return false;
    if (target.result.cpu.arch != b.graph.host.result.cpu.arch) return false;

    return switch (target.result.cpu.arch) {
        .aarch64, .x86_64 => true,
        else => false,
    };
}

fn addUnknownFunctionSupport(
    b: *std.Build,
    loader: *std.Build.Step.Compile,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    vulkan_loader: *std.Build.Dependency,
    vulkan_headers_include: std.Build.LazyPath,
) void {
    const asm_offset = addAsmOffsetTool(b, optimize, vulkan_loader, vulkan_headers_include);
    const run_asm_offset = b.addSystemCommand(&.{
        "sh",
        "-c",
        "tool=\"$1\"; case \"$tool\" in /*) ;; *) tool=\"$(pwd)/$tool\";; esac; mkdir -p \"$(dirname \"$2\")\" && cd \"$(dirname \"$2\")\" && \"$tool\" GAS",
        "generate-vulkan-loader-asm-defines",
    });
    run_asm_offset.addArtifactArg(asm_offset);
    const gen_defines = run_asm_offset.addOutputFileArg("gen_defines.asm");

    loader.root_module.addCMacro("UNKNOWN_FUNCTIONS_SUPPORTED", "1");
    loader.root_module.addCMacro("MODIFY_UNKNOWN_FUNCTION_DECLS", "1");
    loader.root_module.addIncludePath(gen_defines.dirname());
    loader.root_module.addCSourceFiles(.{
        .root = vulkan_loader.path("loader"),
        .files = &.{
            "dev_ext_trampoline.c",
            "phys_dev_ext.c",
            switch (target.result.cpu.arch) {
                .aarch64 => "unknown_ext_chain_gas_aarch.S",
                .x86_64 => "unknown_ext_chain_gas_x86.S",
                else => unreachable,
            },
        },
        .flags = &cFlags,
    });
}

fn addAsmOffsetTool(
    b: *std.Build,
    optimize: std.builtin.OptimizeMode,
    vulkan_loader: *std.Build.Dependency,
    vulkan_headers_include: std.Build.LazyPath,
) *std.Build.Step.Compile {
    const asm_offset = b.addExecutable(.{
        .name = "vulkan-loader-asm-offset",
        .root_module = b.createModule(.{
            .target = b.graph.host,
            .optimize = optimize,
        }),
    });

    asm_offset.root_module.link_libc = true;
    asm_offset.root_module.addIncludePath(vulkan_loader.path("loader"));
    asm_offset.root_module.addIncludePath(vulkan_loader.path("loader/generated"));
    asm_offset.root_module.addIncludePath(vulkan_headers_include);
    addCommonOptions(asm_offset, optimize);
    addPlatformOptions(asm_offset, b.graph.host);
    asm_offset.root_module.addCSourceFiles(.{
        .root = vulkan_loader.path("loader"),
        .files = &.{"asm_offset.c"},
        .flags = &cFlags,
    });

    return asm_offset;
}

fn addCommonOptions(loader: *std.Build.Step.Compile, optimize: std.builtin.OptimizeMode) void {
    loader.root_module.addCMacro("VK_ENABLE_BETA_EXTENSIONS", "1");
    loader.root_module.addCMacro("_GNU_SOURCE", "1");
    loader.root_module.addCMacro("HAVE_ALLOCA_H", "1");
    loader.root_module.addCMacro("HAVE_REALPATH", "1");
    loader.root_module.addCMacro("FALLBACK_CONFIG_DIRS", "\"/etc/xdg\"");
    loader.root_module.addCMacro("FALLBACK_DATA_DIRS", "\"/usr/local/share:/usr/share\"");
    loader.root_module.addCMacro("SYSCONFDIR", "\"/etc\"");

    if (optimize == .Debug) {
        loader.root_module.addCMacro("DEBUG", "1");
        loader.root_module.addCMacro("GIT_BRANCH_NAME", "\"zig-build\"");
        loader.root_module.addCMacro("GIT_TAG_INFO", "\"vulkan-sdk-1.4.357.0\"");
    }
}

fn addPlatformOptions(loader: *std.Build.Step.Compile, target: std.Build.ResolvedTarget) void {
    switch (target.result.os.tag) {
        .macos => {
            loader.root_module.addCMacro("VK_USE_PLATFORM_METAL_EXT", "1");
            loader.root_module.addCMacro("VK_USE_PLATFORM_MACOS_MVK", "1");
        },
        else => unreachable,
    }
}

const cFlags = [_][]const u8{
    "-std=c99",
    "-fvisibility=hidden",
    "-fno-strict-aliasing",
    "-Wall",
    "-Wextra",
    "-Wno-missing-field-initializers",
    "-Wno-unused-parameter",
};

const normalLoaderSources = [_][]const u8{
    "allocation.c",
    "cJSON.c",
    "debug_utils.c",
    "extension_manual.c",
    "gpa_helper.c",
    "generated/vk_loader_extensions.c",
    "loader.c",
    "loader_environment.c",
    "loader_json.c",
    "log.c",
    "settings.c",
    "terminator.c",
    "trampoline.c",
    "unknown_function_handling.c",
    "wsi.c",
};

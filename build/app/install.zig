const std = @import("std");
const assets = @import("../assets/assets.zig");

//Relative installtion paths to the installatin root directory
const paths = struct {
    const resources = "Resources";
    const assets = resources ++ "/Assets";
    const mac_os = "MacOS";
    const frameworks = "Frameworks";
    const frameworks_rpath = "@executable_path/../Frameworks";
};

pub const MacOSBundleConfig = struct {
    bundle_identifier: []const u8,
    bundle_name: []const u8,
    display_name: ?[]const u8 = null,
    development_region: []const u8 = "en",
    version: []const u8 = "0.0.0",
    short_version: []const u8 = "0.0.0",
    minimum_system_version: []const u8 = "12.0",
    high_resolution_capable: bool = true,
};

pub const MacOSInfoPlist = union(enum) {
    generated: MacOSBundleConfig,
    custom: std.Build.LazyPath,
};

/// Which graphics backend the app links, which decides what has to be bundled alongside it.
pub const GfxBackend = enum { vulkan };

pub const InstallationKind = enum {
    default,
    portable,
    dist,
};

pub const InstallInfo = struct {
    b: *std.Build,
    /// The builder that owns the engine's own dependencies. Engine-owned packages (MoltenVK) must
    /// be resolved against it rather than `b`: when a consumer builds, `b` is *theirs* and their
    /// `build.zig.zon` knows nothing about them.
    engine_builder: *std.Build,
    target: std.Build.ResolvedTarget,
    exe: *std.Build.Step.Compile,
    app_name: ?[]const u8 = null,
    assets: AssetInfo,
    gfx_backend: ?GfxBackend = null,
    macos_info_plist: ?MacOSInfoPlist,
};

pub const AssetInfo = struct {
    tools: assets.Tools,
    /// The asset source tree, for installing sources alongside artifacts in non-stripped builds.
    root: std.Build.LazyPath,
    /// The same tree as a plain path — `createArtifacts` resolves source files at configure time,
    /// which `LazyPath` can't do (`getPath` is make-phase-only).
    source_root_path: []const u8,
    registry_path: []const u8,
    optimize: std.builtin.OptimizeMode,
};

pub fn addInstallApp(info: InstallInfo, kind: InstallationKind) *std.Build.Step {
    const step = installStep(info);

    switch (kind) {
        .default => installDefaultApp(step, info),
        .portable => installPortableApp(step, info, false, info.macos_info_plist),
        .dist => installPortableApp(step, info, true, info.macos_info_plist),
    }

    const install_options = info.b.addOptions();
    install_options.addOption(bool, "portable", kind != .default);
    install_options.addOption(bool, "dist", kind == .dist);
    // Resolved against the executable's own directory at startup (`runtime/assets.zig:rootPath`),
    // so the layout is defined only here and a copied install still finds its assets. A baked
    // absolute path would point into this machine's build cache.
    install_options.addOption([]const u8, "assets_subpath", assetsSubpath(info, kind));

    info.exe.root_module.addOptions("install_options", install_options);
    return step;
}

/// The path from the installed executable's directory to its asset artifacts.
fn assetsSubpath(info: InstallInfo, kind: InstallationKind) []const u8 {
    const nested_exe = switch (kind) {
        // `zig-out/bin/<exe>` against `zig-out/Resources/...`
        .default => true,
        // macOS puts the exe in `Contents/MacOS/`; Linux/Windows put it at the install root.
        .portable, .dist => info.target.result.os.tag == .macos,
    };
    const artifacts = paths.assets ++ "/artifacts";
    return if (nested_exe) "../" ++ artifacts else artifacts;
}

fn installDefaultApp(step: *std.Build.Step, info: InstallInfo) void {
    const b = info.b;

    const install_exe = b.addInstallArtifact(info.exe, .{});
    step.dependOn(&install_exe.step);

    // Assets go in for every install kind, not just the packaged ones — otherwise the ordinary
    // `zig build sandbox` workflow produces an app with nothing to load.
    installAssets(step, b, .prefix, info.assets, false);
}

fn installPortableApp(step: *std.Build.Step, info: InstallInfo, is_dist: bool, macos_info_plist: ?MacOSInfoPlist) void {
    switch (info.target.result.os.tag) {
        .macos => return installMacOsAppBundle(
            step,
            info,
            is_dist,
            macos_info_plist orelse @panic("Info.plist config is required for macOS distribution"),
        ),
        .windows, .linux => return installPortableAppWindowLinux(step, info, is_dist),
        else => @panic("app distribution is only defined for macOS, Linux, and Windows"),
    }
}

fn installMacOsAppBundle(step: *std.Build.Step, info: InstallInfo, is_dist: bool, macos_info_plist: MacOSInfoPlist) void {
    const b = info.b;
    const app_name = appNameFromInfoPlist(info, macos_info_plist);
    const install_root = std.Build.InstallDir{
        .custom = b.fmt("{s}.app/Contents", .{app_name}),
    };

    info.exe.root_module.addRPathSpecial(paths.frameworks_rpath);

    const install_exe = b.addInstallArtifact(info.exe, .{
        .dest_dir = .{ .override = install_root },
        .dest_sub_path = b.pathJoin(&.{ paths.mac_os, info.exe.out_filename }),
    });
    step.dependOn(&install_exe.step);

    installAssets(step, info.b, install_root, info.assets, is_dist);

    installInfoPlist(step, b, info, install_root, macos_info_plist);

    if (info.gfx_backend == .vulkan) {
        if (is_dist) {
            installMoltenVkMacOS(step, b, info.engine_builder, install_root);
        } else {
            info.exe.root_module.addRPathSpecial("@executable_path/../lib");
            installVulkanSdkMacOS(step, b, install_root);
        }
    }
}

fn installVulkanSdkMacOS(step: *std.Build.Step, b: *std.Build, install_root: std.Build.InstallDir) void {
    const vulkan_sdk = b.graph.environ_map.get("VULKAN_SDK") orelse @panic("VULKAN_SDK must be set for non-dist macOS Vulkan app installs");
    if (vulkan_sdk.len == 0) {
        @panic("VULKAN_SDK must not be empty for non-dist macOS Vulkan app installs");
    }

    const sdk_root = std.Build.LazyPath{ .cwd_relative = vulkan_sdk };

    installSdkFile(step, b, sdk_root, "lib/libvulkan.1.dylib", install_root, b.pathJoin(&.{ "lib", "libvulkan.1.dylib" }));
    installSdkFile(step, b, sdk_root, "lib/libMoltenVK.dylib", install_root, b.pathJoin(&.{ "lib", "libMoltenVK.dylib" }));
    installSdkFile(step, b, sdk_root, "lib/libVkLayer_khronos_validation.dylib", install_root, b.pathJoin(&.{ "lib", "libVkLayer_khronos_validation.dylib" }));
    installSdkFile(step, b, sdk_root, "share/vulkan/icd.d/MoltenVK_icd.json", install_root, b.pathJoin(&.{ paths.resources, "vulkan", "icd.d", "MoltenVK_icd.json" }));
    installSdkFile(step, b, sdk_root, "share/vulkan/explicit_layer.d/VkLayer_khronos_validation.json", install_root, b.pathJoin(&.{ paths.resources, "vulkan", "explicit_layer.d", "VkLayer_khronos_validation.json" }));
}

fn installSdkFile(step: *std.Build.Step, b: *std.Build, sdk_root: std.Build.LazyPath, source_path: []const u8, install_root: std.Build.InstallDir, dest_rel_path: []const u8) void {
    const install_file = b.addInstallFileWithDir(sdk_root.path(b, source_path), install_root, dest_rel_path);
    step.dependOn(&install_file.step);
}

fn installPortableAppWindowLinux(step: *std.Build.Step, info: InstallInfo, is_dist: bool) void {
    const b = info.b;
    const install_root = std.Build.InstallDir{
        .custom = b.fmt("{s}", .{appName(info)}),
    };

    const install_exe = b.addInstallArtifact(info.exe, .{
        .dest_dir = .{ .override = install_root },
    });
    step.dependOn(&install_exe.step);

    installAssets(step, info.b, install_root, info.assets, is_dist);
}

fn installMoltenVkMacOS(step: *std.Build.Step, b: *std.Build, engine_builder: *std.Build, install_root: std.Build.InstallDir) void {
    // Resolved against the engine's builder, not `b` — `moltenvk` is declared in egg-9's
    // build.zig.zon, and a consumer's has no reason to know it exists.
    if (engine_builder.lazyDependency("moltenvk", .{})) |moltenvk| {
        const dylib = moltenvk.path("MoltenVK/dylib/macOS/libMoltenVK.dylib");
        const install_dylib = b.addInstallFileWithDir(
            dylib,
            install_root,
            b.pathJoin(&.{ paths.frameworks, "libMoltenVK.dylib" }),
        );
        step.dependOn(&install_dylib.step);
    }
}

fn installInfoPlist(
    step: *std.Build.Step,
    b: *std.Build,
    info: InstallInfo,
    install_root_dir: std.Build.InstallDir,
    info_plist: MacOSInfoPlist,
) void {
    const plist = switch (info_plist) {
        .custom => |path| path,
        .generated => |config| generatedInfoPlist(b, info, config),
    };

    step.dependOn(&b.addInstallFileWithDir(
        plist,
        install_root_dir,
        "Info.plist",
    ).step);
}

fn generatedInfoPlist(b: *std.Build, info: InstallInfo, config: MacOSBundleConfig) std.Build.LazyPath {
    const write_files = b.addWriteFiles();
    return write_files.add("Info.plist", b.fmt(
        \\<?xml version="1.0" encoding="UTF-8"?>
        \\<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        \\<plist version="1.0">
        \\<dict>
        \\    <key>CFBundleDevelopmentRegion</key>
        \\    <string>{s}</string>
        \\    <key>CFBundleExecutable</key>
        \\    <string>{s}</string>
        \\    <key>CFBundleIdentifier</key>
        \\    <string>{s}</string>
        \\    <key>CFBundleInfoDictionaryVersion</key>
        \\    <string>6.0</string>
        \\    <key>CFBundleName</key>
        \\    <string>{s}</string>
        \\    <key>CFBundleDisplayName</key>
        \\    <string>{s}</string>
        \\    <key>CFBundlePackageType</key>
        \\    <string>APPL</string>
        \\    <key>CFBundleShortVersionString</key>
        \\    <string>{s}</string>
        \\    <key>CFBundleVersion</key>
        \\    <string>{s}</string>
        \\    <key>LSMinimumSystemVersion</key>
        \\    <string>{s}</string>
        \\    <key>NSHighResolutionCapable</key>
        \\    <{s}/>
        \\</dict>
        \\</plist>
        \\
    , .{
        config.development_region,
        info.exe.out_filename,
        config.bundle_identifier,
        config.bundle_name,
        config.display_name orelse config.bundle_name,
        config.short_version,
        config.version,
        config.minimum_system_version,
        if (config.high_resolution_capable) "true" else "false",
    }));
}

fn installStep(info: InstallInfo) *std.Build.Step {
    const step = info.b.allocator.create(std.Build.Step) catch @panic("OOM");
    step.* = std.Build.Step.init(.{
        .id = .custom,
        .name = appName(info),
        .owner = info.b,
    });
    return step;
}

fn appName(info: InstallInfo) []const u8 {
    return info.app_name orelse info.exe.name;
}

fn appNameFromInfoPlist(info: InstallInfo, info_plist: MacOSInfoPlist) []const u8 {
    return switch (info_plist) {
        .generated => |config| config.bundle_name,
        .custom => appName(info),
    };
}

/// `strip_source` omits the asset *sources*; only a dist build ships without them.
fn installAssets(step: *std.Build.Step, b: *std.Build, install_root: std.Build.InstallDir, asset_info: AssetInfo, strip_source: bool) void {
    const artifacts_dir = assets.createArtifacts(
        b,
        asset_info.registry_path,
        asset_info.source_root_path,
        asset_info.tools,
        asset_info.optimize,
    );

    const artifact_step = b.addInstallDirectory(.{
        .install_dir = install_root,
        .install_subdir = paths.assets ++ "/artifacts",
        .source_dir = artifacts_dir,
    });
    step.dependOn(&artifact_step.step);

    if (!strip_source) {
        const source_step = b.addInstallDirectory(.{
            .install_dir = install_root,
            .install_subdir = paths.assets ++ "/src",
            .source_dir = asset_info.root,
        });
        step.dependOn(&source_step.step);
    }
}

const std = @import("std");

pub const MacOSBundleConfig = struct {
    bundle_identifier: []const u8,
    bundle_name: []const u8,
    display_name: ?[]const u8 = null,
    development_region: []const u8 = "en",
    version: []const u8 = "0.0.0",
    short_version: []const u8 = "0.0.0",
    minimum_system_version: []const u8 = "12.0",
    high_resolution_capable: bool = true,
    icon: ?std.Build.LazyPath = null,
    icon_file_name: []const u8 = "AppIcon.icns",
    copyright: ?[]const u8 = null,
};

pub const MacOSInfoPlist = union(enum) {
    generated: MacOSBundleConfig,
    custom: std.Build.LazyPath,
};

pub const Asset = struct {
    source: std.Build.LazyPath,
    dest_rel_path: []const u8,
    step_dep: ?*std.Build.Step = null,
};

pub const InstallResult = struct {
    step: *std.Build.Step,
    asset_dir: std.Build.LazyPath,
};

pub const InstallInfo = struct {
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    exe: *std.Build.Step.Compile,
    app_name: ?[]const u8 = null,
    assets: []const Asset = &.{},
    gfx_backend: ?enum { vulkan } = null,
};

pub fn installApp(info: InstallInfo) void {
    info.b.getInstallStep().dependOn(addInstallApp(info).step);
}

pub fn addInstallApp(info: InstallInfo) InstallResult {
    const b = info.b;
    const step = installStep(b, b.fmt("install {s} app", .{appName(info)}));

    addInstallOptions(info, .{
        .portable = false,
        .dist = false,
    });

    const install_exe = b.addInstallArtifact(info.exe, .{});
    step.dependOn(&install_exe.step);

    const asset_dir = gatherAssets(b, info.assets);

    return .{ .step = step, .asset_dir = asset_dir };
}

pub fn installPortableApp(
    info: InstallInfo,
    is_dist: bool,
    macos_info_plist: ?MacOSInfoPlist,
) void {
    info.b.getInstallStep().dependOn(addInstallPortableApp(info, is_dist, macos_info_plist).step);
}

pub fn addInstallPortableApp(info: InstallInfo, is_dist: bool, macos_info_plist: ?MacOSInfoPlist) InstallResult {
    addInstallOptions(info, .{
        .portable = true,
        .dist = is_dist,
    });

    switch (info.target.result.os.tag) {
        .macos => return addInstallMacOsAppBundle(
            info,
            is_dist,
            macos_info_plist orelse @panic("Info.plist config is required for macOS distribution"),
        ),
        .windows, .linux => return addInstallPortableAppWindowLinux(info),
        else => @panic("app distribution is only defined for macOS, Linux, and Windows"),
    }
}

const InstallOptions = struct {
    portable: bool,
    dist: bool,
};

fn addInstallOptions(info: InstallInfo, options: InstallOptions) void {
    const build_options = info.b.addOptions();
    build_options.addOption(bool, "portable", options.portable);
    build_options.addOption(bool, "dist", options.dist);
    info.exe.root_module.addOptions("install_options", build_options);
}

fn addInstallMacOsAppBundle(info: InstallInfo, is_dist: bool, macos_info_plist: MacOSInfoPlist) InstallResult {
    const b = info.b;
    const step = installStep(b, b.fmt("install {s} macOS bundle", .{appNameFromInfoPlist(info, macos_info_plist)}));
    const app_name = appNameFromInfoPlist(info, macos_info_plist);
    const app_root = b.fmt("{s}.app", .{app_name});
    const contents_root = b.pathJoin(&.{ app_root, "Contents" });
    const macos_root = b.pathJoin(&.{ contents_root, "MacOS" });
    const resources_root = b.pathJoin(&.{ contents_root, "Resources" });
    const frameworks_root = b.pathJoin(&.{ contents_root, "Frameworks" });

    info.exe.root_module.addRPathSpecial("@executable_path/../Frameworks");

    const install_exe = b.addInstallArtifact(info.exe, .{
        .dest_dir = .{ .override = .prefix },
        .dest_sub_path = b.pathJoin(&.{ macos_root, info.exe.out_filename }),
    });
    step.dependOn(&install_exe.step);

    installInfoPlist(step, b, info, contents_root, macos_info_plist);

    const asset_dir = gatherAssets(b, info.assets);
    const install_assets = b.addInstallDirectory(.{
        .source_dir = asset_dir,
        .install_dir = .prefix,
        .install_subdir = resources_root,
    });
    step.dependOn(&install_assets.step);

    if (info.gfx_backend == .vulkan) {
        if (is_dist) {
            installMoltenVkMacOS(step, b, frameworks_root);
        } else {
            info.exe.root_module.addRPathSpecial("@executable_path/../lib");
            installVulkanSdkMacOS(step, b, contents_root, resources_root);
        }
    }

    return .{ .step = step, .asset_dir = .{ .cwd_relative = b.getInstallPath(.prefix, resources_root) } };
}

fn installVulkanSdkMacOS(step: *std.Build.Step, b: *std.Build, contents_root: []const u8, resources_root: []const u8) void {
    const vulkan_sdk = b.graph.environ_map.get("VULKAN_SDK") orelse @panic("VULKAN_SDK must be set for non-dist macOS Vulkan app installs");
    if (vulkan_sdk.len == 0) {
        @panic("VULKAN_SDK must not be empty for non-dist macOS Vulkan app installs");
    }

    const sdk_root = std.Build.LazyPath{ .cwd_relative = vulkan_sdk };

    installSdkFile(step, b, sdk_root, "lib/libvulkan.1.dylib", b.pathJoin(&.{ contents_root, "lib", "libvulkan.1.dylib" }));
    installSdkFile(step, b, sdk_root, "lib/libMoltenVK.dylib", b.pathJoin(&.{ contents_root, "lib", "libMoltenVK.dylib" }));
    installSdkFile(step, b, sdk_root, "lib/libVkLayer_khronos_validation.dylib", b.pathJoin(&.{ contents_root, "lib", "libVkLayer_khronos_validation.dylib" }));
    installSdkFile(step, b, sdk_root, "share/vulkan/icd.d/MoltenVK_icd.json", b.pathJoin(&.{ resources_root, "vulkan", "icd.d", "MoltenVK_icd.json" }));
    installSdkFile(step, b, sdk_root, "share/vulkan/explicit_layer.d/VkLayer_khronos_validation.json", b.pathJoin(&.{ resources_root, "vulkan", "explicit_layer.d", "VkLayer_khronos_validation.json" }));
}

fn installSdkFile(step: *std.Build.Step, b: *std.Build, sdk_root: std.Build.LazyPath, source_path: []const u8, dest_path: []const u8) void {
    const install_file = b.addInstallFileWithDir(sdk_root.path(b, source_path), .prefix, dest_path);
    step.dependOn(&install_file.step);
}

fn addInstallPortableAppWindowLinux(info: InstallInfo) InstallResult {
    const b = info.b;
    const step = installStep(b, b.fmt("install {s} portable app", .{appName(info)}));
    const app_root = appName(info);
    const resources_root = b.pathJoin(&.{ app_root, "Resources" });

    const install_exe = b.addInstallArtifact(info.exe, .{
        .dest_dir = .{ .override = .prefix },
        .dest_sub_path = b.pathJoin(&.{ app_root, info.exe.out_filename }),
    });
    step.dependOn(&install_exe.step);

    const asset_dir = gatherAssets(b, info.assets);
    const install_assets = b.addInstallDirectory(.{
        .source_dir = asset_dir,
        .install_dir = .prefix,
        .install_subdir = resources_root,
    });
    step.dependOn(&install_assets.step);

    return .{ .step = step, .asset_dir = .{ .cwd_relative = b.getInstallPath(.prefix, resources_root) } };
}

fn installMoltenVkMacOS(step: *std.Build.Step, b: *std.Build, frameworks_root: []const u8) void {
    if (b.lazyDependency("moltenvk", .{})) |moltenvk| {
        const dylib = moltenvk.path("MoltenVK/dylib/macOS/libMoltenVK.dylib");
        const install_dylib = b.addInstallFileWithDir(
            dylib,
            .prefix,
            b.pathJoin(&.{ frameworks_root, "libMoltenVK.dylib" }),
        );
        step.dependOn(&install_dylib.step);
    }
}

fn installInfoPlist(
    step: *std.Build.Step,
    b: *std.Build,
    info: InstallInfo,
    contents_root: []const u8,
    info_plist: MacOSInfoPlist,
) void {
    const plist = switch (info_plist) {
        .custom => |path| path,
        .generated => |config| generatedInfoPlist(b, info, config),
    };

    const install_plist = b.addInstallFileWithDir(
        plist,
        .prefix,
        b.pathJoin(&.{ contents_root, "Info.plist" }),
    );
    step.dependOn(&install_plist.step);

    switch (info_plist) {
        .custom => {},
        .generated => |config| if (config.icon) |icon| {
            const install_icon = b.addInstallFileWithDir(
                icon,
                .prefix,
                b.pathJoin(&.{ contents_root, "Resources", config.icon_file_name }),
            );
            step.dependOn(&install_icon.step);
        },
    }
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

fn gatherAssets(b: *std.Build, assets: []const Asset) std.Build.LazyPath {
    const write_files = b.addWriteFiles();
    for (assets) |asset| {
        _ = write_files.addCopyFile(asset.source, asset.dest_rel_path);
        if (asset.step_dep) |step_dep| {
            write_files.step.dependOn(step_dep);
        }
    }
    return write_files.getDirectory();
}

fn installStep(b: *std.Build, name: []const u8) *std.Build.Step {
    const step = b.allocator.create(std.Build.Step) catch @panic("OOM");
    step.* = std.Build.Step.init(.{
        .id = .custom,
        .name = name,
        .owner = b,
    });
    return step;
}

fn appNameFromInfoPlist(info: InstallInfo, info_plist: MacOSInfoPlist) []const u8 {
    return switch (info_plist) {
        .generated => |config| config.bundle_name,
        .custom => appName(info),
    };
}

fn appName(info: InstallInfo) []const u8 {
    return info.app_name orelse info.exe.name;
}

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
    /// The only asset path an app declares. Everything else is derived from it: `source_path`
    /// values are relative to this file's own directory, so that directory *is* the asset source
    /// tree — which is why there is no second field naming it.
    registry_path: []const u8,
    optimize: std.builtin.OptimizeMode,
};

pub fn addInstallApp(info: InstallInfo, kind: InstallationKind) *std.Build.Step {
    const step = installStep(info);

    switch (kind) {
        .default => installDefaultApp(step, info),
        .portable, .dist => installPortableApp(step, info, kind, info.macos_info_plist),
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

    // `manifest.json` goes in for every install kind — otherwise the ordinary `zig build sandbox`
    // workflow produces an app with nothing to load. The artifacts it names do not: here they stay
    // in the build cache, addressed absolutely.
    installAssets(step, b, .prefix, info.assets, .default);
}

fn installPortableApp(step: *std.Build.Step, info: InstallInfo, kind: InstallationKind, macos_info_plist: ?MacOSInfoPlist) void {
    switch (info.target.result.os.tag) {
        .macos => return installMacOsAppBundle(
            step,
            info,
            kind,
            macos_info_plist orelse @panic("Info.plist config is required for macOS distribution"),
        ),
        .windows, .linux => return installPortableAppWindowLinux(step, info, kind),
        else => @panic("app distribution is only defined for macOS, Linux, and Windows"),
    }
}

fn installMacOsAppBundle(step: *std.Build.Step, info: InstallInfo, kind: InstallationKind, macos_info_plist: MacOSInfoPlist) void {
    const is_dist = kind == .dist;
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

    installAssets(step, info.b, install_root, info.assets, kind);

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

/// Bundles no Vulkan library at all: on Windows the driver's runtime puts `vulkan-1.dll` in
/// System32, and on Linux the distro provides `libvulkan.so.1`. That is why `is_dist` has nothing
/// to do here, unlike in the macOS bundle.
fn installPortableAppWindowLinux(step: *std.Build.Step, info: InstallInfo, kind: InstallationKind) void {
    const b = info.b;
    const install_root = std.Build.InstallDir{
        .custom = b.fmt("{s}", .{appName(info)}),
    };

    const install_exe = b.addInstallArtifact(info.exe, .{
        .dest_dir = .{ .override = install_root },
    });
    step.dependOn(&install_exe.step);

    installAssets(step, info.b, install_root, info.assets, kind);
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

/// What lands under `Resources/Assets/`, which differs by kind:
///
///   * `.default` — `artifacts/manifest.json` and nothing else. The artifacts it names stay in the
///     build cache and are addressed absolutely, so a dev build copies no assets at all. The
///     binary is not relocatable as a result, which is correct for a dev build and is why the
///     packaged kinds do the opposite.
///   * `.portable` — the artifacts, a manifest with paths relative to them, and the asset sources.
///   * `.dist` — as portable, minus the sources.
fn installAssets(step: *std.Build.Step, b: *std.Build, install_root: std.Build.InstallDir, asset_info: AssetInfo, kind: InstallationKind) void {
    // Built for every kind, but only *installed* for the packaged ones. A default build still needs
    // the directory to exist, because the manifest points into it — and because an atlas page has
    // to sit beside its layout for the loader to derive it.
    const artifacts_dir = assets.createArtifacts(
        b,
        asset_info.registry_path,
        asset_info.tools,
        asset_info.optimize,
    );

    // A default build leaves the artifacts in the build cache and names them absolutely, so
    // `zig-out` holds nothing but the executable and this one file. A packaged build copies them
    // and keeps the paths relative, so the install stays movable.
    const packaged = kind != .default;
    const manifest = assets.createManifest(
        b,
        asset_info.tools,
        asset_info.registry_path,
        if (packaged) null else artifacts_dir,
    );
    step.dependOn(&b.addInstallFileWithDir(
        manifest,
        install_root,
        paths.assets ++ "/artifacts/manifest.json",
    ).step);

    if (!packaged) return;

    const artifact_step = b.addInstallDirectory(.{
        .install_dir = install_root,
        .install_subdir = paths.assets ++ "/artifacts",
        .source_dir = artifacts_dir,
    });
    step.dependOn(&artifact_step.step);

    // Only a dist build ships without the asset sources. The tree installed is the directory
    // `registry.json` lives in, so the registry ships beside the sources it describes — correct,
    // since it is authoring data that a dist build strips wholesale.
    if (kind != .dist) {
        const source_step = b.addInstallDirectory(.{
            .install_dir = install_root,
            .install_subdir = paths.assets ++ "/src",
            .source_dir = assets.sourceTree(b, asset_info.registry_path),
        });
        step.dependOn(&source_step.step);
    }
}

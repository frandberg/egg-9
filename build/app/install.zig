const std = @import("std");
const assets = @import("../assets/assets.zig");

// Paths inside the installation root, relative to it.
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

/// Which GPU backend the app links, which decides what has to be bundled alongside it.
pub const ConfiguredGpuBackend = enum { vulkan };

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
    exe: *std.Build.Step.Compile,
    app_name: []const u8,
    /// The top-level step installing it: `install-<app_name>` unless the app says otherwise — a second
    /// app of one name, as a project's export is of its game, needs a step of its own.
    step_name: ?[]const u8 = null,
    kind: InstallationKind,
    assets: AssetInfo,
    gfx_backend: ?ConfiguredGpuBackend = null,
    macos_info_plist: ?MacOSInfoPlist,
};

pub const AssetInfo = struct {
    tools: assets.Tools,
    /// The only asset path an app declares. Everything else is derived from it: `source_path`
    /// values are relative to this file's own directory, so that directory *is* the asset source
    /// tree — which is why there is no second field naming it.
    registry_path: []const u8,
};

pub fn addInstallApp(info: InstallInfo) *std.Build.Step {
    const step = installStep(info);

    switch (info.kind) {
        .default => installDefaultApp(step, info),
        .portable, .dist => installPortableApp(step, info, info.kind),
    }
    return step;
}

/// The `install_options` module the runtime reads: where the assets sit relative to the executable,
/// and whether the Vulkan library comes from a bundle. Attached when the executable is created
/// (`App.create`), not when it is installed: the runtime does not compile without it, and an exe
/// built by a step other than the install — a test, a run step of a consumer's own — would fail from
/// inside the engine. The values depend only on the installation kind, which is the app's.
pub fn addInstallOptions(info: InstallInfo) void {
    const install_options = info.b.addOptions();
    install_options.addOption(bool, "portable", info.kind != .default);
    install_options.addOption(bool, "dist", info.kind == .dist);
    // Resolved against the executable's own directory at startup (`runtime/asset_manager/install_root.zig:rootPath`),
    // so the layout is defined only here and a copied install still finds its assets. A baked
    // absolute path would point into this machine's build cache.
    install_options.addOption([]const u8, "assets_subpath", assetsSubpath(info, info.kind));
    info.exe.root_module.addOptions("install_options", install_options);
}

/// The platform the executable is actually built for, read off its root module.
///
/// One source, like the optimize mode in `assetArtifacts`. `InstallInfo` used to carry a `target`
/// beside the `exe`, and a disagreement between them would have wrapped a Linux binary in a macOS
/// bundle. It cannot now: this *is* the exe's target, so the configure-time decision here and the
/// compile-time `builtin.os.tag` in `vulkan/Loader.zig` are the same value by construction.
fn targetOs(info: InstallInfo) std.Target.Os.Tag {
    const target = info.exe.root_module.resolved_target orelse
        @panic("the app executable's root module has no resolved target");
    return target.result.os.tag;
}

/// The path from the installed executable's directory to its assets.
///
/// No `artifacts/` level: that existed only to separate built artifacts from the installed asset
/// *sources*, and nothing installs sources any more.
fn assetsSubpath(info: InstallInfo, kind: InstallationKind) []const u8 {
    return switch (kind) {
        // `zig-out/bin/<exe>` against `zig-out/Resources/<app>/Assets`.
        .default => info.b.fmt("../{s}", .{assetsDir(info, kind)}),
        // macOS puts the exe in `Contents/MacOS/`; Linux/Windows put it at the install root.
        .portable, .dist => if (targetOs(info) == .macos) "../" ++ paths.assets else paths.assets,
    };
}

/// Where the assets are installed, relative to the install root.
///
/// **Per app for a `.default` install**, because every app in one build graph shares the same
/// `zig-out`: two apps both writing `Resources/Assets/manifest.json` meant whichever installed last
/// won, and the other app loaded the wrong registry's uuids. Packaged kinds already install each app
/// into its own root (a `.app` bundle, or a directory named for the app), so they keep the plain path.
fn assetsDir(info: InstallInfo, kind: InstallationKind) []const u8 {
    return switch (kind) {
        .default => info.b.fmt("{s}/{s}/Assets", .{ paths.resources, info.app_name }),
        .portable, .dist => paths.assets,
    };
}

fn installDefaultApp(step: *std.Build.Step, info: InstallInfo) void {
    const b = info.b;

    const install_exe = b.addInstallArtifact(info.exe, .{});
    step.dependOn(&install_exe.step);

    // Manifest only: the artifacts stay in the build cache and the manifest names them absolutely,
    // so `zig-out` holds the executable and that one file. Under a step of its own as well,
    // `install-<app>-assets`: the assets alone, for an app running while they are rebuilt
    // (`Declaration.reload_assets`) — reinstalling its executable then would write over a running
    // program for nothing.
    const artifacts = assetArtifacts(info);
    const assets_step = b.step(b.fmt("{s}-assets", .{stepName(info)}), b.fmt("Install the {s} app's assets alone", .{appName(info)}));
    installAssetManifest(assets_step, b, .prefix, assetsDir(info, .default), info.assets, artifacts);
    step.dependOn(assets_step);
}

fn installPortableApp(step: *std.Build.Step, info: InstallInfo, kind: InstallationKind) void {
    switch (targetOs(info)) {
        .macos => return installMacOsAppBundle(
            step,
            info,
            kind,
            info.macos_info_plist orelse @panic("Info.plist config is required for macOS distribution"),
        ),
        .windows, .linux => return installPortableAppWindowsLinux(step, info),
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

    const artifacts = assetArtifacts(info);
    installAssetManifest(step, b, install_root, paths.assets, info.assets, null);
    installAssetTree(step, b, install_root, artifacts);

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
    // An environment read the configure cache cannot track, so the cached configuration must not be
    // reused: a changed `VULKAN_SDK` has to re-run configure. Only portable macOS installs pay this.
    b.graph.poisonCache();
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
/// System32, and on Linux the distro provides `libvulkan.so.1`.
///
/// It therefore takes no `kind`: with asset sources no longer installed, nothing here varies
/// between `.portable` and `.dist`, so the two produce identical output on these platforms. They
/// differ only on macOS, where `is_dist` chooses MoltenVK over the local Vulkan SDK.
fn installPortableAppWindowsLinux(step: *std.Build.Step, info: InstallInfo) void {
    const b = info.b;
    const install_root = std.Build.InstallDir{
        .custom = b.fmt("{s}", .{appName(info)}),
    };

    const install_exe = b.addInstallArtifact(info.exe, .{
        .dest_dir = .{ .override = install_root },
    });
    step.dependOn(&install_exe.step);

    const artifacts = assetArtifacts(info);
    installAssetManifest(step, b, install_root, paths.assets, info.assets, null);
    installAssetTree(step, b, install_root, artifacts);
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

/// The step everything installing one app hangs off, exposed as `zig build install-<app>`.
///
/// A named top-level step because Zig 0.17's build graph has no custom step kind: steps are a fixed
/// set of tags serialized for the make phase, and a top-level step is the one that only groups.
fn installStep(info: InstallInfo) *std.Build.Step {
    return info.b.step(stepName(info), info.b.fmt("Install the {s} app and its assets", .{appName(info)}));
}

fn stepName(info: InstallInfo) []const u8 {
    return info.step_name orelse info.b.fmt("install-{s}", .{appName(info)});
}

fn appName(info: InstallInfo) []const u8 {
    return info.app_name;
}

fn appNameFromInfoPlist(info: InstallInfo, info_plist: MacOSInfoPlist) []const u8 {
    return switch (info_plist) {
        .generated => |config| config.bundle_name,
        .custom => appName(info),
    };
}

/// The artifacts directory.
///
/// Built for every kind: a packaged build installs it, and a default build leaves it in the cache
/// for `manifest.json` to name absolutely. Either way the directory is what guarantees an atlas
/// page sits beside its layout, which is how the loader derives it.
fn assetArtifacts(info: InstallInfo) std.Build.LazyPath {
    // The optimize mode comes off the executable's own root module, not from a field beside the
    // registry path. `AssetInfo` used to carry one, and its only reader was the shader compiler —
    // so shaders could be built `--debug` against a `ReleaseFast` binary with nothing to catch it.
    const optimize = info.exe.root_module.optimize orelse .debug;
    return assets.createArtifacts(
        info.b,
        info.assets.tools.shader_compiler,
        info.assets.tools.asset_baker,
        info.assets.registry_path,
        optimize,
    );
}

/// Installs `manifest.json`. **Every install kind** — without it the ordinary `zig build sandbox`
/// workflow produces an app with nothing to load.
///
/// `artifact_root` decides how the paths inside it read. A default build passes the artifacts
/// directory, making them absolute into the build cache, which is what lets that kind copy no
/// assets at all; a packaged build passes `null` and gets paths relative to the directory this
/// manifest is installed into.
fn installAssetManifest(
    step: *std.Build.Step,
    b: *std.Build,
    install_root: std.Build.InstallDir,
    assets_dir: []const u8,
    asset_info: AssetInfo,
    artifact_root: ?std.Build.LazyPath,
) void {
    const manifest = assets.createManifest(
        b,
        asset_info.tools.asset_registry,
        asset_info.registry_path,
        artifact_root,
    );
    step.dependOn(&b.addInstallFileWithDir(
        manifest,
        install_root,
        b.fmt("{s}/{s}", .{ assets_dir, assets.manifest_file_name }),
    ).step);
}

/// Installs the artifacts themselves. **Packaged kinds only** — a default build deliberately copies
/// nothing, leaving them in the cache where the manifest names them.
fn installAssetTree(
    step: *std.Build.Step,
    b: *std.Build,
    install_root: std.Build.InstallDir,
    artifacts_dir: std.Build.LazyPath,
) void {
    step.dependOn(&b.addInstallDirectory(.{
        .install_dir = install_root,
        .install_subdir = paths.assets,
        .source_dir = artifacts_dir,
    }).step);
}

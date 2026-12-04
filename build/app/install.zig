//! Installing an app: the executable and its assets, plainly or packaged (a macOS `.app` bundle with
//! its Info.plist and Vulkan library, or a directory for Windows and Linux). Imports only `std`,
//! `assets.zig` and the GPU backends' names (`src/config/gpu.zig`, pure `std`) — never `App.zig`, which
//! imports this.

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

/// The GPU backends an app can be built on: the runtime's names for them, read by relative path.
pub const GpuApi = @import("../../src/config/gpu.zig").GpuApi;
/// The window systems an app can be built on, as the runtime names them.
pub const WindowSystemApi = @import("../../src/config/window_system.zig").WindowSystemApi;

/// `default` is a development install: the executable and its manifest, which names the artifacts
/// where they sit in the build cache. `portable` and `dist` package the app with its artifacts, and
/// differ only on macOS, where `dist` bundles MoltenVK and `portable` the local Vulkan SDK's libraries.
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
    /// Executables installed beside `exe` (`App.Options.helpers`).
    helpers: []const *std.Build.Step.Compile = &.{},
    /// The GPU backend it is built on, which decides what has to be bundled alongside it.
    gpu: GpuApi,
    window_system: WindowSystemApi,
    macos_info_plist: ?MacOSInfoPlist,
};

pub const AssetInfo = struct {
    tools: assets.Tools,
    /// The only asset path an app declares: every `source_path` in it is relative to its directory,
    /// so that directory is the asset source tree.
    registry_path: []const u8,
};

pub fn addInstallApp(info: InstallInfo) *std.Build.Step {
    const step = addInstallStep(info);

    switch (info.kind) {
        .default => installDefaultApp(step, info),
        .portable, .dist => installPortableApp(step, info),
    }
    return step;
}

/// The `install_options` module the runtime reads: where the assets sit relative to the executable,
/// whether the Vulkan library comes from a bundle, and the GPU backend and window system it is built
/// on. Attached when the executable is created (`App.create`), not when it is installed: the runtime
/// does not compile without it, so an exe built by any other step — a test, a consumer's own run step
/// — must already have it.
pub fn addInstallOptions(info: InstallInfo) void {
    const install_options = info.b.addOptions();
    install_options.addOption(InstallationKind, "kind", info.kind);
    // Resolved against the executable's own directory at startup (`runtime/asset_manager/install_root.zig:findInstallRoot`),
    // so the layout is defined only here and a copied install still finds its assets. Not an absolute
    // path, which would point into this machine's build cache.
    install_options.addOption([]const u8, "assets_subpath", assetsSubpath(info));
    install_options.addOption(GpuApi, "gpu", info.gpu);
    install_options.addOption(WindowSystemApi, "window_system", info.window_system);
    info.exe.root_module.addOptions("install_options", install_options);
}

/// The platform the executable is built for, read off its root module — never a `target` beside it,
/// so the bundle chosen here and the compile-time `builtin.os.tag` in `vulkan/device/Loader.zig` are
/// the same value by construction.
fn targetOs(info: InstallInfo) std.Target.Os.Tag {
    const target = info.exe.root_module.resolved_target orelse
        @panic("the app executable's root module has no resolved target");
    return target.result.os.tag;
}

/// The path from the installed executable's directory to its assets.
fn assetsSubpath(info: InstallInfo) []const u8 {
    return switch (info.kind) {
        // `zig-out/bin/<exe>` against `zig-out/Resources/<app>/Assets`.
        .default => info.b.fmt("../{s}", .{assetsDir(info)}),
        // macOS puts the exe in `Contents/MacOS/`; Linux/Windows put it at the install root.
        .portable, .dist => if (targetOs(info) == .macos) "../" ++ paths.assets else paths.assets,
    };
}

/// Where the assets are installed, relative to the install root.
///
/// **Per app for a `.default` install**: every app in one build graph shares `zig-out`, and one
/// `Resources/Assets/manifest.json` would be whichever app installed last. Packaged kinds install each
/// app into its own root (a `.app` bundle, or a directory named for the app), so they keep the plain path.
fn assetsDir(info: InstallInfo) []const u8 {
    return switch (info.kind) {
        .default => info.b.fmt("{s}/{s}/Assets", .{ paths.resources, info.app_name }),
        .portable, .dist => paths.assets,
    };
}

fn installDefaultApp(step: *std.Build.Step, info: InstallInfo) void {
    const b = info.b;

    const install_exe = b.addInstallArtifact(info.exe, .{});
    step.dependOn(&install_exe.step);
    installHelpers(step, info, .default, null);

    // Manifest only: the artifacts stay in the build cache and the manifest names them absolutely,
    // so `zig-out` holds the executable and that one file. Under a step of its own as well,
    // `install-<app>-assets`: the assets alone, for an app running while they are rebuilt
    // (`Declaration.reload_assets`) — reinstalling its executable then would write over a running
    // program for nothing.
    const artifacts = createAssetArtifacts(info);
    const assets_step = b.step(b.fmt("{s}-assets", .{stepName(info)}), b.fmt("Install the {s} app's assets alone", .{info.app_name}));
    installAssetManifest(assets_step, b, .prefix, assetsDir(info), info.assets, artifacts);
    step.dependOn(assets_step);
}

fn installPortableApp(step: *std.Build.Step, info: InstallInfo) void {
    switch (targetOs(info)) {
        .macos => return installMacOsAppBundle(
            step,
            info,
            info.macos_info_plist orelse @panic("Info.plist config is required for macOS distribution"),
        ),
        .windows, .linux => return installPortableAppWindowsLinux(step, info),
        else => @panic("app distribution is only defined for macOS, Linux, and Windows"),
    }
}

fn installMacOsAppBundle(step: *std.Build.Step, info: InstallInfo, macos_info_plist: MacOSInfoPlist) void {
    const is_dist = info.kind == .dist;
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
    installHelpers(step, info, .{ .override = install_root }, paths.mac_os);

    const artifacts = createAssetArtifacts(info);
    installAssetManifest(step, b, install_root, paths.assets, info.assets, null);
    installAssetTree(step, b, install_root, artifacts);

    installInfoPlist(step, b, info, install_root, macos_info_plist);

    if (info.gpu == .vulkan) {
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
/// `.portable` and `.dist` produce identical output on these platforms. They differ only on macOS,
/// where `.dist` chooses MoltenVK over the local Vulkan SDK.
fn installPortableAppWindowsLinux(step: *std.Build.Step, info: InstallInfo) void {
    const b = info.b;
    const install_root = std.Build.InstallDir{ .custom = info.app_name };

    const install_exe = b.addInstallArtifact(info.exe, .{
        .dest_dir = .{ .override = install_root },
    });
    step.dependOn(&install_exe.step);
    installHelpers(step, info, .{ .override = install_root }, null);

    const artifacts = createAssetArtifacts(info);
    installAssetManifest(step, b, install_root, paths.assets, info.assets, null);
    installAssetTree(step, b, install_root, artifacts);
}

/// Installs each of the app's helpers where its executable is: `dest_dir`, under `sub_dir` when the
/// executable is (a bundle's `MacOS/`, where Apple puts helper tools beside the main executable).
fn installHelpers(step: *std.Build.Step, info: InstallInfo, dest_dir: std.Build.Step.InstallArtifact.Options.Dir, sub_dir: ?[]const u8) void {
    for (info.helpers) |helper| {
        const install_helper = info.b.addInstallArtifact(helper, .{
            .dest_dir = dest_dir,
            .dest_sub_path = if (sub_dir) |dir| info.b.pathJoin(&.{ dir, helper.out_filename }) else null,
        });
        step.dependOn(&install_helper.step);
    }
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
        .generated => |config| generateInfoPlist(b, info, config),
    };

    step.dependOn(&b.addInstallFileWithDir(
        plist,
        install_root_dir,
        "Info.plist",
    ).step);
}

fn generateInfoPlist(b: *std.Build, info: InstallInfo, config: MacOSBundleConfig) std.Build.LazyPath {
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

/// The step everything installing one app hangs off, exposed as `zig build install-<app>` — a
/// top-level step, since Zig 0.17 has no custom step kind to group with (`build/CLAUDE.md`).
fn addInstallStep(info: InstallInfo) *std.Build.Step {
    return info.b.step(stepName(info), info.b.fmt("Install the {s} app and its assets", .{info.app_name}));
}

fn stepName(info: InstallInfo) []const u8 {
    return info.step_name orelse info.b.fmt("install-{s}", .{info.app_name});
}

fn appNameFromInfoPlist(info: InstallInfo, info_plist: MacOSInfoPlist) []const u8 {
    return switch (info_plist) {
        .generated => |config| config.bundle_name,
        .custom => info.app_name,
    };
}

/// The artifacts directory.
///
/// Built for every kind: a packaged build installs it, and a default build leaves it in the cache
/// for `manifest.json` to name absolutely. Either way the directory is what guarantees an atlas
/// page sits beside its layout, which is how the loader derives it.
fn createAssetArtifacts(info: InstallInfo) std.Build.LazyPath {
    // The optimize mode comes off the executable's own root module, never a field beside the registry
    // path, so shaders are always built for the binary's mode.
    const optimize = info.exe.root_module.optimize orelse .debug;
    return assets.createArtifacts(
        info.b,
        info.assets.tools.shader_compiler,
        info.assets.tools.shader_converter,
        info.assets.tools.asset_baker,
        info.assets.registry_path,
        optimize,
    );
}

/// Installs `manifest.json`. **Every install kind** — without it the ordinary `run`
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

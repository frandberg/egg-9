//! An application built on the engine, and how it is installed: its executable — the engine's
//! runtime with the app's module linked in — its name, its assets and its platform bundle, each
//! stated once, so the name on the executable is the name in the macOS bundle. `egg9.project.add`
//! makes a project's apps through it.

const std = @import("std");

// Bound as `installation` rather than `install`: `pub fn install` below would otherwise collide
// with the import at container scope.
const installation = @import("install.zig");

const App = @This();

b: *std.Build,
engine_builder: *std.Build,
name: []const u8,
exe: *std.Build.Step.Compile,
/// How it is installed. A property of the app, not of the install call: the executable is compiled
/// for it (`install_options`), so it is decided when the executable is created.
installation_kind: InstallationKind,
install_step_name: ?[]const u8,
assets: AssetInfo,
helpers: []const *std.Build.Step.Compile,
gpu: GpuApi,
window_system: WindowSystemApi,
macos_info_plist: ?MacOSInfoPlist,

pub const Options = struct {
    name: []const u8,
    /// The builder that owns the engine's modules and its own dependencies: `dep.builder` for egg-9
    /// as a dependency, `b` inside egg-9's own build. Engine-owned modules and packages resolve
    /// against it, never against `b`, which is the caller's.
    engine_builder: *std.Build,
    /// The program's module, imported by the runtime as `app`: it declares `app_desc`
    /// (`src/application/CLAUDE.md`).
    app_module: *std.Build.Module,
    installation_kind: InstallationKind = .default,
    /// The step installing it, when `install-<name>` is another app's — a project's export is its
    /// game under the same name.
    install_step_name: ?[]const u8 = null,
    assets: AssetInfo,
    /// Executables installed beside the app's own, in every kind, for the app to run: the editor's
    /// build tools. Built for the app's target, since they run where it does.
    helpers: []const *std.Build.Step.Compile = &.{},
    /// The GPU backend it is built on, its build's `-Dgpu`: the runtime is compiled with that backend
    /// alone, and an install bundles what it needs.
    gpu: GpuApi,
    /// The window system it is built on, its build's `-Dwindow-system`, the runtime compiled with that
    /// one alone. Cocoa presents through Metal alone.
    window_system: WindowSystemApi,
    macos_info_plist: ?MacOSInfoPlist = null,
};

/// The install-facing vocabulary, re-exported so a caller needs only this file.
pub const InstallationKind = installation.InstallationKind;
pub const MacOSBundleConfig = installation.MacOSBundleConfig;
pub const MacOSInfoPlist = installation.MacOSInfoPlist;
pub const AssetInfo = installation.AssetInfo;
pub const GpuApi = installation.GpuApi;
pub const WindowSystemApi = installation.WindowSystemApi;

/// The GPU backend a program for `target` is built on unless its build's `-Dgpu` says otherwise: Metal
/// on macOS, Vulkan elsewhere.
pub fn defaultGpu(target: std.Target) GpuApi {
    return if (target.os.tag == .macos) .metal else .vulkan;
}

/// The window system a program for `target` on `gpu` is built on unless its build's `-Dwindow-system`
/// says otherwise: Cocoa on macOS with Metal, GLFW elsewhere and with Vulkan.
pub fn defaultWindowSystem(target: std.Target, gpu: GpuApi) WindowSystemApi {
    return if (target.os.tag == .macos and gpu == .metal) .cocoa else .glfw;
}

/// The GPU backend and window system an app is built on, read from its build's `-Dgpu` and
/// `-Dwindow-system` for `target` — `subject` names what in each option's description.
pub fn readPlatformOptions(b: *std.Build, target: std.Target, subject: []const u8) struct { GpuApi, WindowSystemApi } {
    const gpu = b.option(GpuApi, "gpu", b.fmt("The GPU backend {s} is built on: metal (macOS's default) or vulkan", .{subject})) orelse defaultGpu(target);
    const window_system = b.option(WindowSystemApi, "window-system", b.fmt("The window system {s} is built on: cocoa (macOS's default with Metal) or glfw", .{subject})) orelse defaultWindowSystem(target, gpu);
    return .{ gpu, window_system };
}

pub fn create(b: *std.Build, options: Options) App {
    // The engine's `runtime` module is the executable's root, and a template: each app roots its own
    // clone, since binding `"app"` onto the shared module would rebind it for every app in the graph.
    // A `Module.CreateOptions` field the template sets beyond these three must be copied here too, or
    // the app silently builds with the default (`build/CLAUDE.md`, known hazards).
    const template = options.engine_builder.modules.get("runtime") orelse
        @panic("egg-9's 'runtime' module is missing; was the engine's build() run?");

    const runtime_module = options.engine_builder.createModule(.{
        .root_source_file = template.root_source_file.?,
        .target = template.resolved_target,
        .optimize = template.optimize,
    });
    var imports = template.import_table.iterator();
    while (imports.next()) |entry| {
        runtime_module.addImport(entry.key_ptr.*, entry.value_ptr.*);
    }
    runtime_module.addImport("app", options.app_module);
    // The window system's module, the GPU backend's and the one where the two meet, alone: a module
    // imported is a module whose libraries are linked.
    const os = template.resolved_target.?.result.os.tag;
    const macos_only = options.gpu == .metal or options.window_system == .cocoa;
    if (macos_only and os != .macos) {
        std.debug.panic("-Dgpu={t} -Dwindow-system={t} builds for macOS alone; {s} is built for {t}", .{ options.gpu, options.window_system, options.name, os });
    }
    const platform_modules: [3][]const u8 = .{
        switch (options.window_system) {
            .glfw => "glfw_api",
            .cocoa => "cocoa_api",
        },
        switch (options.gpu) {
            .vulkan => "vulkan_api",
            .metal => "metal_api",
        },
        switch (options.gpu) {
            .vulkan => switch (options.window_system) {
                .glfw => "vulkan_glfw_integration",
                .cocoa => std.debug.panic("-Dwindow-system=cocoa presents through Metal alone; {s} is built with -Dgpu=vulkan", .{options.name}),
            },
            .metal => switch (options.window_system) {
                .glfw => "metal_glfw_integration",
                .cocoa => "metal_cocoa_integration",
            },
        },
    };
    for (platform_modules) |name| {
        const module = options.engine_builder.modules.get(name) orelse {
            // A macOS module is absent until darwin-zig is fetched, which configuring again follows.
            if (macos_only) continue;
            std.debug.panic("egg-9's '{s}' module is missing; was the engine's build() run?", .{name});
        };
        runtime_module.addImport(name, module);
    }

    const app: App = .{
        .b = b,
        .engine_builder = options.engine_builder,
        .name = options.name,
        .exe = b.addExecutable(.{
            .name = options.name,
            .root_module = runtime_module,
        }),
        .installation_kind = options.installation_kind,
        .install_step_name = options.install_step_name,
        .assets = options.assets,
        .helpers = options.helpers,
        .gpu = options.gpu,
        .window_system = options.window_system,
        .macos_info_plist = options.macos_info_plist,
    };
    // Here rather than in `install`, so the executable compiles whichever step builds it.
    installation.addInstallOptions(app.installInfo());
    return app;
}

/// Installs the executable and its assets, as `installation_kind` says. Returns the step, so the
/// caller can hang `getInstallStep` or a run step off it.
pub fn install(self: App) *std.Build.Step {
    return installation.addInstallApp(self.installInfo());
}

fn installInfo(self: App) installation.InstallInfo {
    return .{
        .b = self.b,
        .engine_builder = self.engine_builder,
        .exe = self.exe,
        .app_name = self.name,
        .step_name = self.install_step_name,
        .kind = self.installation_kind,
        .assets = self.assets,
        .helpers = self.helpers,
        .gpu = self.gpu,
        .window_system = self.window_system,
        .macos_info_plist = self.macos_info_plist,
    };
}

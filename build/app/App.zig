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
audio: AudioApi,
macos_info_plist: ?MacOSInfoPlist,
resources: []const Resource,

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
    macos_info_plist: ?MacOSInfoPlist = null,
    /// Files and directories a packaged app carries in its bundle beside its assets, for it to read
    /// at run time (`installation.Resource`). A default install carries none.
    resources: []const Resource = &.{},
};

/// The install-facing vocabulary, re-exported so a caller needs only this file.
pub const InstallationKind = installation.InstallationKind;
pub const MacOSBundleConfig = installation.MacOSBundleConfig;
pub const MacOSInfoPlist = installation.MacOSInfoPlist;
pub const AssetInfo = installation.AssetInfo;
pub const Resource = installation.Resource;
pub const GpuApi = installation.GpuApi;
pub const WindowSystemApi = installation.WindowSystemApi;
pub const AudioApi = installation.AudioApi;

/// The GPU backend, the window system and the audio output a program for `os` is built on: Metal on
/// Cocoa, and Core Audio, on macOS. The target's alone, never an option: each platform has one of each.
fn choosePlatform(os: std.Target.Os.Tag) struct { GpuApi, WindowSystemApi, AudioApi } {
    return switch (os) {
        .macos => .{ .metal, .cocoa, .coreaudio },
        else => std.debug.panic("egg-9 builds programs for macOS, not {t}: Windows and Linux are the vulkan-glfw branch's", .{os}),
    };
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
    // The window system's module, the GPU backend's, the one where the two meet and the audio
    // output's, alone: a module imported is a module whose libraries are linked.
    const gpu, const window_system, const audio = choosePlatform(template.resolved_target.?.result.os.tag);
    const platform_modules: [4][]const u8 = switch (gpu) {
        .metal => .{ "cocoa_api", "metal_api", "metal_cocoa_integration", switch (audio) {
            .coreaudio => "coreaudio_api",
        } },
    };
    for (platform_modules) |name| {
        // A macOS module is absent until darwin-zig is fetched, which configuring again follows.
        const module = options.engine_builder.modules.get(name) orelse continue;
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
        .gpu = gpu,
        .window_system = window_system,
        .audio = audio,
        .macos_info_plist = options.macos_info_plist,
        .resources = options.resources,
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
        .exe = self.exe,
        .app_name = self.name,
        .step_name = self.install_step_name,
        .kind = self.installation_kind,
        .assets = self.assets,
        .helpers = self.helpers,
        .gpu = self.gpu,
        .window_system = self.window_system,
        .audio = self.audio,
        .macos_info_plist = self.macos_info_plist,
        .resources = self.resources,
    };
}

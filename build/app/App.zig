//! An application built on the engine, and how it gets installed.
//!
//! Installation is not a separate concern from the app — every input `install.zig` needs (the
//! executable, the name, the asset tree, the platform bundle config) is already a property of the
//! app. Holding them here means they are stated once: the name that ends up on the executable is
//! the same one that ends up in the macOS bundle.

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
gfx_backend: ?ConfiguredGpuBackend,
macos_info_plist: ?MacOSInfoPlist,

pub const Options = struct {
    name: []const u8,
    /// The builder that owns the engine's modules and its own dependencies. Consuming egg-9 as a
    /// package that is `dep.builder`; building inside the engine's own repo it is just `b`. Not a
    /// `*Dependency`, because `Dependency.module` is only a lookup in this builder anyway — taking
    /// the builder is what lets both paths share this code.
    engine_builder: *std.Build,
    /// The application's own module — the one implementing the `Application` interface.
    app_module: *std.Build.Module,
    installation_kind: InstallationKind = .default,
    /// The step installing it, when `install-<name>` is another app's — a project's export is its
    /// game under the same name.
    install_step_name: ?[]const u8 = null,
    assets: AssetInfo,
    gfx_backend: ?ConfiguredGpuBackend = null,
    macos_info_plist: ?MacOSInfoPlist = null,
};

/// The install-facing vocabulary, re-exported so a caller needs only this file.
pub const InstallationKind = installation.InstallationKind;
pub const MacOSBundleConfig = installation.MacOSBundleConfig;
pub const MacOSInfoPlist = installation.MacOSInfoPlist;
pub const AssetInfo = installation.AssetInfo;
pub const ConfiguredGpuBackend = installation.ConfiguredGpuBackend;

pub fn create(b: *std.Build, options: Options) App {
    // The engine's `runtime` module is the executable's root — that the app is linked in as an
    // import rather than being the root is an engine detail, so the caller doesn't state it.
    //
    // Cloned, not used directly: binding `"app"` onto the shared module would rebind it for every
    // app in the graph, so two apps would silently both get the second one's code. The engine's
    // `runtime` module is a template; each app roots its own copy.
    //
    // Cloning rather than rebuilding from scratch, because the import list cannot be reconstructed
    // by name: seven of the eight are `addModule`'d in the engine and so live in
    // `engine_builder.modules`, but `zigimg` comes from the zigimg *dependency's* builder and is
    // not registered here. Copying `import_table` is the only route that gets all of them, and it
    // needs nothing a consumer lacks. Sharing the imported module pointers is correct — none is
    // app-specific, and module-level linkage rides along, which is what keeps `glfw_api`'s
    // `linkLibrary(glfw)` attached.
    //
    // If the template ever sets a `Module.CreateOptions` field beyond these — `link_libc`,
    // `single_threaded`, `strip`, … — it has to be copied here too, or the app silently builds with
    // the default. See CLAUDE.md's "known hazards".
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
        .gfx_backend = options.gfx_backend,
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
        .gfx_backend = self.gfx_backend,
        .macos_info_plist = self.macos_info_plist,
    };
}

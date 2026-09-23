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
target: std.Build.ResolvedTarget,
name: []const u8,
exe: *std.Build.Step.Compile,
assets: AssetInfo,
gfx_backend: ?GfxBackend,
macos_info_plist: ?MacOSInfoPlist,

pub const Options = struct {
    name: []const u8,
    target: std.Build.ResolvedTarget,
    /// The builder that owns the engine's modules and its own dependencies. Consuming egg-9 as a
    /// package that is `dep.builder`; building inside the engine's own repo it is just `b`. Not a
    /// `*Dependency`, because `Dependency.module` is only a lookup in this builder anyway — taking
    /// the builder is what lets both paths share this code.
    engine_builder: *std.Build,
    /// The application's own module — the one implementing the `Application` interface.
    app_module: *std.Build.Module,
    assets: AssetInfo,
    gfx_backend: ?GfxBackend = null,
    macos_info_plist: ?MacOSInfoPlist = null,
};

/// The install-facing vocabulary, re-exported so a caller needs only this file.
pub const InstallationKind = installation.InstallationKind;
pub const MacOSBundleConfig = installation.MacOSBundleConfig;
pub const MacOSInfoPlist = installation.MacOSInfoPlist;
pub const AssetInfo = installation.AssetInfo;
pub const GfxBackend = installation.GfxBackend;

pub fn create(b: *std.Build, options: Options) App {
    // The engine's `runtime` module is the executable's root — that the app is linked in as an
    // import rather than being the root is an engine detail, so the caller doesn't state it.
    //
    // Note: this mutates the shared `runtime` module rather than instantiating one per app, so a
    // second app in the same graph would rebind `"app"` for both. Fine while there is one app;
    // see CLAUDE.md's "known hazards".
    const runtime_module = options.engine_builder.modules.get("runtime") orelse
        @panic("egg-9's 'runtime' module is missing; was the engine's build() run?");
    runtime_module.addImport("app", options.app_module);

    return .{
        .b = b,
        .engine_builder = options.engine_builder,
        .target = options.target,
        .name = options.name,
        .exe = b.addExecutable(.{
            .name = options.name,
            .root_module = runtime_module,
        }),
        .assets = options.assets,
        .gfx_backend = options.gfx_backend,
        .macos_info_plist = options.macos_info_plist,
    };
}

/// Installs the executable and its assets. Returns the step, so the caller can hang `getInstallStep`
/// or a run step off it.
pub fn install(self: App, kind: InstallationKind) *std.Build.Step {
    return installation.addInstallApp(.{
        .b = self.b,
        .engine_builder = self.engine_builder,
        .target = self.target,
        .exe = self.exe,
        .app_name = self.name,
        .assets = self.assets,
        .gfx_backend = self.gfx_backend,
        .macos_info_plist = self.macos_info_plist,
    }, kind);
}

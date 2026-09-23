//! The sandbox example's build.
//!
//! A standalone package depending on the engine through `build.zig.zon`, so it takes the same path
//! a downstream project takes: it reaches the engine only through what the engine's `build.zig`
//! exposes and what `b.dependency` publishes — never by importing engine files. (Zig enforces the
//! second half: a file outside the package root is an "import of file outside module path" error.)
//! If something needed here isn't reachable that way, the engine's public surface has a gap.

const std = @import("std");

/// The engine's `build.zig` namespace: its build-time API.
const egg9 = @import("egg_9");
const App = egg9.App;
const assets = egg9.assets;

const mac_os_bundle_config = App.MacOSBundleConfig{
    .bundle_identifier = "dev.frandberg.egg-9.sandbox",
    .bundle_name = "Sandbox",
};

// The assets this app guarantees exist. `registry.json` is the source of truth — it is
// hand-authorable and committed — so this is not a mirror of it: `zig build update-registry`
// reconciles these entries into the file (updating source_path/metadata, preserving uuids) and
// leaves every entry not named here alone.
const sandbox_assets = [_]assets.AssetSpec{
    .{
        .name = "test_texture",
        .source_path = "textures/test_texture.png",
        .metadata = .{ .texture = .{ .color_space = .linear, .usage = .color } },
    },
    .{
        .name = "triangle_vert",
        .source_path = "shaders/triangle.vert",
        .metadata = .{ .shader = .{ .stage = .vertex } },
    },
    .{
        .name = "triangle_frag",
        .source_path = "shaders/triangle.frag",
        .metadata = .{ .shader = .{ .stage = .fragment } },
    },
};

const registry_path_str = "assets/registry.json";
const asset_source_root = "assets/src";

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // Builds the engine's graph in a child builder and publishes its modules and artifacts.
    const engine = b.dependency("egg_9", .{ .target = target, .optimize = optimize });

    const installation_kind = b.option(App.InstallationKind, "SBInstallKind", "How to install the Sandbox app") orelse .default;

    const sandbox_module = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "egg-9", .module = engine.module("egg-9") }},
    });

    // Names every registry asset as a typed handle, so `asset_names.test_texture` is a compile
    // error if the asset is renamed or removed — rather than an `AssetNotFound` at run time.
    sandbox_module.addAnonymousImport("asset_names", .{
        .root_source_file = assets.assetNames(b, registry_path_str),
        .imports = &.{.{ .name = "asset", .module = engine.module("asset") }},
    });

    // Opt-in, never part of the default graph: it writes a committed source file, and the artifact
    // graph below is built from `registry.json` at configure time — so a newly declared asset needs
    // `zig build update-registry` before an ordinary build can see it.
    const update_registry_step = b.step("update-registry", "Update registry.json from the declared assets");
    update_registry_step.dependOn(assets.updateRegistry(b, registry_path_str, &sandbox_assets));

    const source_root = b.path(asset_source_root);

    // Artifacts and the manifest are produced and installed by `addInstallApp` below, for every
    // install kind — there is no separate asset step to keep in step with it.
    const tools = assets.Tools.get(engine);

    const app = App.create(b, .{
        .name = "Sandbox",
        .target = target,
        .engine = engine,
        .app_module = sandbox_module,
        .assets = .{
            .tools = tools,
            .root = source_root,
            .source_root_path = asset_source_root,
            .registry_path = registry_path_str,
            .optimize = optimize,
        },
        .gfx_backend = .vulkan,
        .macos_info_plist = .{ .generated = mac_os_bundle_config },
    });

    const install_step = app.install(installation_kind);
    b.getInstallStep().dependOn(install_step);

    const run_step = b.step("sandbox", "Run the sandbox app");

    const run_cmd = b.addRunArtifact(app.exe);
    run_step.dependOn(&run_cmd.step);

    run_cmd.step.dependOn(install_step);

    if (b.args) |args| {
        run_cmd.addArgs(args);
    }
}

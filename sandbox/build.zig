//! The sandbox example's build.
//!
//! Built by the engine's own `build.zig` so that engine and example move together — one `zig build`
//! rebuilds both. That is a convenience of living in this repo, **not** the intended shape for a
//! real project: a downstream consumer declares egg-9 in its `build.zig.zon` and reaches it via
//! `@import("egg_9")` plus `b.dependency`. That path is real and has been exercised; see the note
//! in CLAUDE.md.
//!
//! To keep the two honest, this file still goes only through the engine's **public** build API —
//! the same `App` and `assets` a consumer sees — rather than reaching into `build/` internals. The
//! single difference is how it gets a handle on the engine: `Modules` passed in directly, where a
//! consumer would call `b.dependency(...)`.

const std = @import("std");

/// The engine's `build.zig` namespace: its build-time API. A consumer writes `@import("egg_9")`
/// for the same thing.
const egg9 = @import("../build.zig");
const App = egg9.App;
const assets = egg9.assets;
const modules = @import("../build/internal/modules.zig");

const mac_os_bundle_config = App.MacOSBundleConfig{
    .bundle_identifier = "dev.frandberg.egg-9.sandbox",
    .bundle_name = "Sandbox",
};

// The assets this app guarantees exist. `registry.json` is the source of truth — it is
// hand-authorable and committed — so this is not a mirror of it: `zig build update-registry`
// reconciles these entries into the file (updating source_path/metadata, preserving uuids) and
// leaves every entry not named here alone.
// `color_space = .srgb` on every one of these, not `.linear`: the swapchain picks an sRGB format and
// `SceneTarget` inherits it, so a texture declared linear is sampled without decode and then encoded
// again on write — the whole scene comes out washed out. `.linear` is for data that is not colour:
// normal maps, masks, roughness.
const sandbox_assets = [_]assets.AssetSpec{
    .{
        .name = "test_texture",
        .source_path = "textures/test_texture.png",
        .metadata = .{ .texture = .{ .color_space = .srgb, .usage = .color } },
    },
    // RGBA with a left-to-right alpha ramp. Exists so blending is observable: the other texture is
    // opaque RGB, against which blended and unblended output are identical.
    .{
        .name = "test_alpha_texture",
        .source_path = "textures/test_alpha.png",
        .metadata = .{ .texture = .{ .color_space = .srgb, .usage = .color } },
    },
    // A sprite sheet: one page image plus named regions, in Aseprite/TexturePacker JSON. One entry,
    // not two — the layout names its own page, so the pair is a single asset. Covers all four frame
    // shapes on purpose: plain, trimmed, rotated, and rotated-and-trimmed.
    .{
        .name = "test_atlas",
        .source_path = "atlases/test_atlas.json",
        .metadata = .{ .atlas = .{ .color_space = .srgb } },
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

const registry_path_str = "sandbox/assets/registry.json";
const asset_source_root = "sandbox/assets/src";

pub fn add(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    engine_modules: modules.Modules,
) void {
    const installation_kind = b.option(App.InstallationKind, "SBInstallKind", "How to install the Sandbox app") orelse .default;

    const sandbox_module = b.createModule(.{
        .root_source_file = b.path("sandbox/src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "egg-9", .module = engine_modules.engine }},
    });

    // Names every registry asset as a typed handle, so `asset_names.test_texture` is a compile
    // error if the asset is renamed or removed — rather than an `AssetNotFound` at run time.
    sandbox_module.addAnonymousImport("asset_names", .{
        .root_source_file = assets.assetNames(b, registry_path_str, asset_source_root),
        .imports = &.{.{ .name = "asset", .module = engine_modules.asset }},
    });

    // Opt-in, never part of the default graph: it writes a committed source file, and the artifact
    // graph below is built from `registry.json` at configure time — so a newly declared asset needs
    // `zig build update-registry` before an ordinary build can see it.
    const update_registry_step = b.step("update-registry", "Update registry.json from the declared assets");
    update_registry_step.dependOn(assets.updateRegistry(b, registry_path_str, &sandbox_assets));

    const source_root = b.path(asset_source_root);

    // Artifacts and the manifest are produced and installed by `addInstallApp` below, for every
    // install kind — there is no separate asset step to keep in step with it.
    // A consumer would write `assets.Tools.get(dep)`; in-tree the artifact is already to hand.
    const tools: assets.Tools = .{ .shader_compiler = engine_modules.shader_compiler };

    const app = App.create(b, .{
        .name = "Sandbox",
        .target = target,
        .engine_builder = b,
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

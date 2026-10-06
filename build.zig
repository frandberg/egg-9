//! The engine's build.
//!
//! Its `pub` declarations below are the package's build-time API: a downstream `build.zig` that
//! does `@import("egg_9")` sees exactly this namespace and nothing else, so anything a consumer
//! needs must be re-exported here. `sandbox/` is the first consumer — see `sandbox/build.zig`.

const std = @import("std");
const modules = @import("build/internal/modules.zig");
const sandbox = @import("sandbox/build.zig");

/// An application built on the engine, and how it is installed.
pub const App = @import("build/app/App.zig");
/// The asset pipeline, as a *consumer* sees it.
///
/// Declared member by member rather than re-exporting `build/assets/assets.zig`, because that file
/// also holds what `build/app/install.zig` needs — `createArtifacts`, `createManifest`,
/// `artifact_names`, `manifest_file_name` — which are `pub` there only because Zig has no friend
/// visibility. A consumer never calls them: `App.install` is what produces artifacts, and there is
/// deliberately no separate asset step.
///
/// So adding a line here is a decision to support that declaration downstream, not a formality.
pub const assets = struct {
    pub const Tools = asset_pipeline.Tools;
    pub const registryCommand = asset_pipeline.registryCommand;
    pub const assetNames = asset_pipeline.assetNames;
};

const asset_pipeline = @import("build/assets/assets.zig");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const engine_modules = modules.createModules(b, target, optimize);

    addTests(b, engine_modules);

    // The example, built from this same script so engine and app move together. A real project
    // consumes egg-9 as a package instead — see `sandbox/build.zig`'s header.
    sandbox.add(b, target, optimize, engine_modules);
}

/// Only the modules that actually have tests today — the rest of the tree is mid-refactor, and a
/// step that can't build is worse than one with narrow coverage. Add modules here as they gain
/// tests.
///
/// Each `addTest` root is a *module*, and a module's tests are not collected by a root that merely
/// imports it — which is why `asset_ops` needs its own line below even though `asset_tool` imports
/// it. Miss that and the step builds, reports success and runs nothing.
fn addTests(b: *std.Build, engine_modules: modules.Modules) void {
    const test_step = b.step("test", "Run unit tests (asset formats and registry ops, uuids, atlas rect conversion, CLI flag generation, draw order, view culling)");
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.asset })).step);
    // `utils` for `uuid.zig`, which moved here from `asset` — without this its tests build and
    // never run.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.utils })).step);
    // `core` for `assets/Atlas.zig`: the pixels-to-texcoords conversion, where the atlas rotation
    // and trim conventions actually live. Everything else in `core` is interface declarations.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.core })).step);
    // `engine` for `BatchRenderer`'s draw order and view culling, and `Orthographic`'s world
    // bounds — all pure enough to test without a GPU, which is otherwise the only way to construct
    // a renderer.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.engine })).step);
    // `asset_tool` for the `add` flag parsing, which is generated from `MetaData`'s own fields and
    // is the one part of the tool with logic rather than plumbing. Its root module is already
    // host-targeted, which is what `addTest` needs.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.asset_tool.root_module })).step);
    // `asset_ops` separately: a module's tests are not collected by a root that imports it, so
    // `asset_tool`'s step above does not reach the shared registry operations.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.asset_ops })).step);
    // `math` for `Vector`/`Matrix`/`Transform` — fifteen tests that nothing ran, since `math` was not a
    // root here and `engine` merely imports it. Exactly the trap the paragraph above describes, and it
    // needed the `test {}` block in `math/root.zig` too: a test step alone collected zero.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = engine_modules.math })).step);
}

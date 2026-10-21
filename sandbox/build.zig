//! The sandbox example's build.
//!
//! Built by the engine's own `build.zig` so that engine and example move together — one `zig build`
//! rebuilds both. That is a convenience of living in this repo, **not** the intended shape for a
//! real project: a downstream consumer declares egg-9 in its `build.zig.zon` and reaches it via
//! `@import("egg_9")` plus `b.dependency`. That path is real and has been exercised; see the note
//! in CLAUDE.md.
//!
//! To keep the two honest, this file goes only through the engine's **public** build API — the same
//! `project.add` a project's `build.zig` calls — rather than reaching into `build/` internals. The
//! single difference is how it gets a handle on the engine: its builder and tools, at hand here, where
//! a project calls `b.dependency(...)`.

const std = @import("std");

/// The engine's `build.zig` namespace: its build-time API. A consumer writes `@import("egg_9")`
/// for the same thing.
const egg9 = @import("../build.zig");
const modules = @import("../build/internal/modules.zig");

/// The sandbox, a project like any other (`project.zon`): its game, its program, its app (`zig build
/// sandbox`), its export, its editor and its registry tool, all from `egg9.project.add`.
pub fn add(b: *std.Build, engine_modules: modules.Modules) egg9.project.Added {
    return egg9.project.add(b, .{
        // A consumer writes `.fromDependency(b.dependency("egg_9", …))`; in-tree the engine's builder
        // and tools are already to hand.
        .engine = .{
            .builder = b,
            .tools = .{
                .shader_compiler = engine_modules.shader_compiler,
                .asset_registry = engine_modules.asset_registry,
                .asset_baker = engine_modules.asset_baker,
            },
        },
        .description = @import("project.zon"),
        .root = "sandbox",
        .run_step = "sandbox",
    });
}

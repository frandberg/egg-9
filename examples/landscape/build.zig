//! Landscape's build: everything comes from its project.zon through egg-9 (`egg9.project.add`) —
//! `run`, `export --prefix <dir>`, `asset-reg -- …`, `game-library` — each run with the editor's build
//! tools, by the editor or `egg9 build <this directory> <step>`.

const std = @import("std");
const egg9 = @import("egg_9");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const engine = b.dependency("egg_9", .{ .target = target, .optimize = optimize });
    _ = egg9.project.add(b, .{
        .engine = .fromDependency(engine),
        .description = @import("project.zon"),
    });
}

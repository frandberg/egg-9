//! The platformer's build: one call to `egg9.project.add`, which makes every step from `project.zon` —
//! `run`, `export --prefix <dir>`, `asset-reg -- …` and `game-library` — each run with the editor's
//! build tools, by the editor or `egg9 build examples/platformer <step>`.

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

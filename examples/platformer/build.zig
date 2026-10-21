//! The platformer's build: one call to `egg9.project.add`, which makes every step from `project.zon` —
//! `zig build run`, `zig build editor`, `zig build export --prefix <dir>`, `zig build asset-reg -- …`
//! and `zig build game-library`.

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

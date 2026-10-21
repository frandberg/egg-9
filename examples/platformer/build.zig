//! Platformer's build: everything comes from its project.zon through egg-9 (`egg9.project.add`) —
//! `zig build run`, `zig build editor`, `zig build export --prefix <dir>`, `zig build asset-reg -- …`.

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

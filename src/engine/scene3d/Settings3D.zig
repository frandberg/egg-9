//! What a 3D scene has exactly one of, beside its entities: how it is lit, what shows behind it, which
//! camera it starts with, and which way things fall. Written in the scene file's `settings` block, and only when not all
//! default. Each part is the system's that uses it, as a component is.

const std = @import("std");
const math = @import("math");
const asset = @import("asset");
const scene = @import("scene3d.zig");
const Environment = @import("../renderer3d/light/Environment.zig");

const Settings3D = @This();

/// How the scene is lit and its light reaches a display: its ambient, bloom, exposure and tonemap.
environment: Environment = .{},
/// What shows wherever nothing is drawn, linear.
clear_color: math.Color = .{ .r = 0.1, .g = 0.1, .b = 0.1, .a = 1 },
/// The entity whose `camera` the scene is first seen through, or `null` for none.
camera: ?asset.EntityUuid = null,
/// What every dynamic body falls by, in meters per second per second.
gravity: math.Vec3f = .{ .x = 0, .y = -9.8, .z = 0 },

/// The rules settings keep against their scene: the starting camera names an entity of it with a
/// `camera` component (`error.UnknownCamera`). What a load checks (`scene3d.load`), and a tool before
/// saving.
pub fn check(self: Settings3D, of: *const scene.Scene3D) error{UnknownCamera}!void {
    if (self.camera) |uuid| if (!of.has(uuid, .camera)) return error.UnknownCamera;
}

test "a 3D scene's starting camera names an entity with a camera, or nothing" {
    var authored = scene.Scene3D.init(std.testing.allocator);
    defer authored.deinit();
    const view: asset.EntityUuid = .fromInt(0x00000000_0000_4000_8000_000000000001);
    const other: asset.EntityUuid = .fromInt(0x00000000_0000_4000_8000_000000000002);
    try authored.put(view, .{ .camera = .{} });
    try authored.put(other, .{});
    try (Settings3D{}).check(&authored);
    try (Settings3D{ .camera = view }).check(&authored);
    try std.testing.expectError(error.UnknownCamera, (Settings3D{ .camera = other }).check(&authored));
}

//! A scene's environment: how it is lit and tonemapped, from the first entity holding one.

const std = @import("std");
const scene = @import("scene.zig");
const Environment = @import("../renderer2d/light/lights.zig").Environment;

/// The environment of the first entity, in uuid order, that has one — or `null`, which an app reads as
/// "unlit, untonemapped": every default. One per scene is the rule; a second is ignored, not merged.
pub fn findEnvironment(of: *const scene.Scene) ?Environment {
    var it = of.constQuery(&.{.environment});
    const found = it.next() orelse return null;
    return found.environment.*;
}

test "a scene's environment is its first entity's, and none is none" {
    var authored = scene.Scene.init(std.testing.allocator);
    defer authored.deinit();
    try std.testing.expectEqual(@as(?Environment, null), findEnvironment(&authored));
    const later: @import("asset").EntityUuid = .fromInt(0x00000000_0000_4000_8000_000000000002);
    const first: @import("asset").EntityUuid = .fromInt(0x00000000_0000_4000_8000_000000000001);
    try authored.put(later, .{ .environment = .{ .exposure = 2 } });
    try authored.put(first, .{ .environment = .{ .exposure = 3 } });
    try std.testing.expectEqual(@as(f32, 3), findEnvironment(&authored).?.exposure);
}

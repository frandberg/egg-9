//! Where an entity is drawn: in the world, or on the screen layer. One rule, asked by whatever draws
//! a scene — its own `ScreenAnchor`, else its nearest ancestor's, else the world.

const std = @import("std");
const asset = @import("asset");
const scene = @import("scenes.zig");
const screen = @import("../renderer2d/screen/screen.zig");
const Hierarchy = @import("hierarchy.zig").Hierarchy;

const SceneData = scene.SceneData;

/// Where `uuid` is drawn: on the screen layer from its own anchor or its nearest ancestor's, else in
/// the world. Its transform, and its children's, are then in points from that anchor.
pub fn findSpace(authored: *const SceneData, placed: *const Hierarchy, uuid: asset.EntityUuid) screen.Space {
    var at: ?asset.EntityUuid = uuid;
    while (at) |entity| : (at = placed.parent(entity)) {
        if (authored.constGet(entity, .screen_anchor)) |anchor| return .{ .screen = anchor.anchor };
    }
    return .world;
}

/// The first entity on the screen layer that has what only the world has — a body, a light, a
/// tilemap, a tilemap collider or a camera — or whose anchor is under a parent, which would place its
/// points from somewhere in the world; `null` for none: what a scene's load refuses.
pub fn findScreenConflict(authored: *const SceneData, placed: *const Hierarchy) ?asset.EntityUuid {
    for (authored.uuids()) |uuid| {
        if (findSpace(authored, placed, uuid) == .world) continue;
        const entity = authored.entity(uuid).?;
        if (entity.screen_anchor != null and entity.parent != null) return uuid;
        if (entity.body != null or entity.light != null or entity.tilemap != null or entity.tilemap_collider != null or entity.camera != null) return uuid;
    }
    return null;
}

fn testUuid(n: u8) asset.EntityUuid {
    return .fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

test "an entity is on the screen by its own anchor or an ancestor's, else in the world" {
    var authored: SceneData = .init(std.testing.allocator);
    defer authored.deinit();
    const at: @import("../entities/entities.zig").Transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } };
    try authored.put(testUuid(1), .{ .tag = try .fromText("hud"), .transform = at, .screen_anchor = .{ .anchor = .bottom_right } });
    try authored.put(testUuid(2), .{ .tag = try .fromText("score"), .parent = testUuid(1), .transform = at });
    try authored.put(testUuid(3), .{ .tag = try .fromText("crate"), .transform = at });
    var placed = try Hierarchy.build(std.testing.allocator, &authored, .fail);
    defer placed.deinit();
    try std.testing.expectEqual(screen.Space{ .screen = .bottom_right }, findSpace(&authored, &placed, testUuid(1)));
    try std.testing.expectEqual(screen.Space{ .screen = .bottom_right }, findSpace(&authored, &placed, testUuid(2)));
    try std.testing.expectEqual(screen.Space.world, findSpace(&authored, &placed, testUuid(3)));
    try std.testing.expectEqual(@as(?asset.EntityUuid, null), findScreenConflict(&authored, &placed));
    // A light under the HUD is one the screen layer cannot have.
    try authored.add(testUuid(2), .light, .{});
    try std.testing.expect(findScreenConflict(&authored, &placed).?.eql(testUuid(2)));
    // Nor an anchor under a parent.
    _ = authored.remove(testUuid(2), .light);
    try authored.add(testUuid(3), .screen_anchor, .{});
    try authored.add(testUuid(3), .parent, testUuid(1));
    try std.testing.expect(findScreenConflict(&authored, &placed).?.eql(testUuid(3)));
}

//! The rule that a tag is one entity's, applied to a scene in memory — `asset.scene`'s statement of
//! it, which the build applies to a scene file. Generic over the authored set: any `storage.Store`
//! whose components hold a `Tag` under `asset.scene.tag_component` (`checkTagComponent`).

const std = @import("std");
const asset = @import("asset");
const Tag = @import("tag.zig").Tag;

/// A compile error unless `Components` holds the `Tag` component under `asset.scene.tag_component`,
/// the key the build reads every entity's tag from without the engine. Each kind of scene states it
/// for its set.
pub fn checkTagComponent(comptime Components: type) void {
    const key = asset.scene.tag_component;
    if (!@hasField(Components, key) or @FieldType(Components, key) != Tag) {
        @compileError("the build reads an entity's tag under \"" ++ key ++ "\" (`asset.scene.tag_component`), so that must be the `Tag` component");
    }
}

/// A tag more than one entity of a scene has: the tag, and every entity using it, in uuid order.
pub const TagConflict = struct {
    tag: []const u8,
    entities: []const asset.EntityUuid,
};

/// Every tag more than one entity of `authored` has — `asset.scene.findTagConflicts`'s rule, applied to
/// a scene in memory: what a tool checks before writing a scene the build would refuse. Everything
/// returned is in `arena`; a conflict's `tag` points into the scene, valid while it is unchanged.
pub fn findTagConflicts(comptime Authored: type, arena: std.mem.Allocator, authored: *const Authored) std.mem.Allocator.Error![]const TagConflict {
    var tags: std.ArrayList([]const u8) = .empty;
    var uuids: std.ArrayList(asset.EntityUuid) = .empty;
    var tagged = authored.constQuery(&.{.tag});
    while (tagged.next()) |entity| {
        try tags.append(arena, entity.tag.text());
        try uuids.append(arena, entity.uuid);
    }
    const found = try asset.scene.findTagConflicts(arena, tags.items);
    const conflicts = try arena.alloc(TagConflict, found.len);
    for (found, conflicts) |by_index, *conflict| {
        const users = try arena.alloc(asset.EntityUuid, by_index.entities.len);
        for (by_index.entities, users) |index, *user| user.* = uuids.items[index];
        conflict.* = .{ .tag = by_index.tag, .entities = users };
    }
    return conflicts;
}

/// The entity of `authored` tagged `tag`, other than `except`: whose the tag already is, for a tool
/// about to give it to `except` — `null` when it is free. The first in uuid order, if the scene already
/// holds a conflict.
pub fn findTagOwner(comptime Authored: type, authored: *const Authored, tag: []const u8, except: ?asset.EntityUuid) ?asset.EntityUuid {
    var tagged = authored.constQuery(&.{.tag});
    while (tagged.next()) |entity| {
        if (except) |own| if (entity.uuid.eql(own)) continue;
        if (std.mem.eql(u8, entity.tag.text(), tag)) return entity.uuid;
    }
    return null;
}

/// The first entity of `authored`, in uuid order, with no tag: every entity of a scene has one, since
/// a tag is what code and an editor know it by. `null` when none lacks one. An override entry is not an
/// entity of its own and has none (`scene2d.OverrideEntry`). A scene file holding one fails the build
/// (`asset.scene.readEntityTags`) and a load; a tool checks before saving.
pub fn findUntagged(comptime Authored: type, authored: *const Authored) ?asset.EntityUuid {
    for (authored.uuids()) |uuid| if (!authored.has(uuid, .tag) and !authored.isOverrideEntry(uuid)) return uuid;
    return null;
}

/// A set of a tag and a place, standing for any kind of scene's.
const TestScene = @import("storage/storage.zig").Store(struct {
    tag: Tag,
    transform: @import("math").Transform2D,
}, void, .scene2d);

fn testUuid(n: u8) asset.EntityUuid {
    return .fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

test "an entity with no tag is found, the first in uuid order" {
    var authored: TestScene = .init(std.testing.allocator);
    defer authored.deinit();
    try authored.put(testUuid(1), .{ .tag = try .fromText("player") });
    try std.testing.expectEqual(@as(?asset.EntityUuid, null), findUntagged(TestScene, &authored));
    try authored.put(testUuid(5), .{});
    try authored.put(testUuid(3), .{ .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } } });
    try std.testing.expect(findUntagged(TestScene, &authored).?.eql(testUuid(3)));
}

test "every tag two entities share is found with every entity using it, and a tag's owner is found" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var authored: TestScene = .init(std.testing.allocator);
    defer authored.deinit();
    try authored.put(testUuid(1), .{ .tag = try .fromText("coin") });
    try authored.put(testUuid(2), .{ .tag = try .fromText("saw") });
    try authored.put(testUuid(3), .{});
    try std.testing.expectEqual(@as(usize, 0), (try findTagConflicts(TestScene, arena.allocator(), &authored)).len);
    try std.testing.expect(findTagOwner(TestScene, &authored, "saw", null).?.eql(testUuid(2)));
    // An entity's own tag is not taken from it.
    try std.testing.expectEqual(@as(?asset.EntityUuid, null), findTagOwner(TestScene, &authored, "saw", testUuid(2)));
    try std.testing.expectEqual(@as(?asset.EntityUuid, null), findTagOwner(TestScene, &authored, "crate", null));

    try authored.put(testUuid(4), .{ .tag = try .fromText("coin") });
    try authored.put(testUuid(5), .{ .tag = try .fromText("saw") });
    try authored.put(testUuid(6), .{ .tag = try .fromText("coin") });
    const conflicts = try findTagConflicts(TestScene, arena.allocator(), &authored);
    try std.testing.expectEqual(@as(usize, 2), conflicts.len);
    try std.testing.expectEqualStrings("coin", conflicts[0].tag);
    try std.testing.expectEqual(@as(usize, 3), conflicts[0].entities.len);
    for (conflicts[0].entities, [_]u8{ 1, 4, 6 }) |uuid, n| try std.testing.expect(uuid.eql(testUuid(n)));
    try std.testing.expectEqualStrings("saw", conflicts[1].tag);
    try std.testing.expect(conflicts[1].entities[1].eql(testUuid(5)));
    // With a conflict, the owner of a shared tag is another entity whichever one asks.
    try std.testing.expect(findTagOwner(TestScene, &authored, "coin", testUuid(1)).?.eql(testUuid(4)));
}

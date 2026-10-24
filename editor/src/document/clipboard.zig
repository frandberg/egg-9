//! Copying entities out of a scene and pasting them into one, as text: the clipboard holds a scene
//! file of the copied entities (`editor/CLAUDE.md`, the clipboard). Pasted entities are copies under
//! fresh uuids (`SceneData.insertCopies`).

const std = @import("std");
const engine = @import("egg-9");

const EntityUuid = engine.asset.EntityUuid;
const SceneData = engine.scene.SceneData;

/// The entities `uuids` of `scene` as a scene file, zero-terminated for the system clipboard. Caller
/// owns it.
pub fn writeFragment(allocator: std.mem.Allocator, scene: *const SceneData, uuids: []const EntityUuid) ![:0]u8 {
    var copied = SceneData.init(allocator);
    defer copied.deinit();
    for (uuids) |uuid| try copied.put(uuid, scene.entity(uuid) orelse continue);
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    try copied.save(&out.writer, null);
    return out.toOwnedSliceSentinel(0);
}

/// Add the entities a fragment holds to `scene` under fresh uuids, and return those uuids. Caller owns
/// the slice; `scene`'s allocator.
pub fn paste(scene: *SceneData, random: std.Random, text: []const u8, diagnostics: ?*engine.scene.storage.Diagnostics) ![]EntityUuid {
    var pasted = try SceneData.parse(scene.allocator, text, diagnostics);
    defer pasted.deinit();
    return scene.insertCopies(random, &pasted);
}

fn testUuid(n: u8) EntityUuid {
    return EntityUuid.fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

test "copied entities paste back as copies: the same values under fresh uuids" {
    const gpa = std.testing.allocator;
    var scene = SceneData.init(gpa);
    defer scene.deinit();
    try scene.put(testUuid(1), .{ .transform = .{ .position = .{ .x = 3, .y = 0, .z = 0 } }, .tag = try .fromText("crate") });
    try scene.put(testUuid(2), .{ .tag = try .fromText("bush") });
    try scene.put(testUuid(3), .{ .tag = try .fromText("not me") });

    const text = try writeFragment(gpa, &scene, &.{ testUuid(1), testUuid(2) });
    defer gpa.free(text);

    var prng = std.Random.DefaultPrng.init(9);
    const copies = try paste(&scene, prng.random(), text, null);
    defer gpa.free(copies);
    try std.testing.expectEqual(@as(usize, 2), copies.len);
    try std.testing.expectEqual(@as(usize, 5), scene.count());
    for (copies, [_]u8{ 1, 2 }) |copy, original| {
        try std.testing.expect(!copy.eql(testUuid(original)));
        try std.testing.expect(engine.scene.storage.eql(SceneData.Entity, scene.entity(testUuid(original)).?, scene.entity(copy).?));
    }
}

test "text that is not a scene is refused, and changes nothing" {
    const gpa = std.testing.allocator;
    var scene = SceneData.init(gpa);
    defer scene.deinit();
    var prng = std.Random.DefaultPrng.init(9);
    try std.testing.expectError(error.NotASceneFile, paste(&scene, prng.random(), "{\"hello\":1}", null));
    try std.testing.expectEqual(@as(usize, 0), scene.count());
}

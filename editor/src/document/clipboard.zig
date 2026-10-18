//! Copying entities out of a scene and pasting them into one, as text.
//!
//! **The clipboard holds a scene file** — the selected entities, saved in the scene format. So copied
//! entities survive a round trip through any text editor, paste between two editors of the same game,
//! and are checked on the way in by the same parser as a level: text that is not a scene is refused
//! with the parser's own error. Pasted entities get fresh uuids (`Scene.insertCopies`), with references
//! among them following them and references outside kept.

const std = @import("std");
const engine = @import("egg-9");

const EntityUuid = engine.asset.EntityUuid;

/// The entities `uuids` of `scene` as a scene file, zero-terminated for the system clipboard. Caller
/// owns it.
pub fn fragment(comptime Scene: type, allocator: std.mem.Allocator, scene: *const Scene, uuids: []const EntityUuid) ![:0]u8 {
    var copied = Scene.init(allocator);
    defer copied.deinit();
    for (uuids) |uuid| try copied.put(uuid, scene.entity(uuid) orelse continue);
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    try copied.save(&out.writer, null);
    return out.toOwnedSliceSentinel(0);
}

/// Add the entities a fragment holds to `scene` under fresh uuids, and return those uuids. Caller owns
/// the slice; `scene`'s allocator.
pub fn paste(comptime Scene: type, scene: *Scene, random: std.Random, text: []const u8, diagnostics: ?*engine.entities.Diagnostics) ![]EntityUuid {
    var pasted = try Scene.parse(scene.allocator, text, diagnostics);
    defer pasted.deinit();
    return scene.insertCopies(random, &pasted);
}

const TestScene = engine.entities.Store(struct { health: struct { hp: u8 }, tag: engine.utils.BoundedString(8) });

fn testUuid(n: u8) EntityUuid {
    return EntityUuid.fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

test "copied entities paste back as copies: the same values under fresh uuids" {
    const gpa = std.testing.allocator;
    var scene = TestScene.init(gpa);
    defer scene.deinit();
    try scene.put(testUuid(1), .{ .health = .{ .hp = 3 }, .tag = try .fromText("crate") });
    try scene.put(testUuid(2), .{ .tag = try .fromText("bush") });
    try scene.put(testUuid(3), .{ .tag = try .fromText("not me") });

    const text = try fragment(TestScene, gpa, &scene, &.{ testUuid(1), testUuid(2) });
    defer gpa.free(text);

    var prng = std.Random.DefaultPrng.init(9);
    const copies = try paste(TestScene, &scene, prng.random(), text, null);
    defer gpa.free(copies);
    try std.testing.expectEqual(@as(usize, 2), copies.len);
    try std.testing.expectEqual(@as(usize, 5), scene.count());
    for (copies, [_]u8{ 1, 2 }) |copy, original| {
        try std.testing.expect(!copy.eql(testUuid(original)));
        try std.testing.expect(engine.entities.eql(TestScene.Entity, scene.entity(testUuid(original)).?, scene.entity(copy).?));
    }
}

test "text that is not a scene is refused, and changes nothing" {
    const gpa = std.testing.allocator;
    var scene = TestScene.init(gpa);
    defer scene.deinit();
    var prng = std.Random.DefaultPrng.init(9);
    try std.testing.expectError(error.NotASceneFile, paste(TestScene, &scene, prng.random(), "{\"hello\":1}", null));
    try std.testing.expectEqual(@as(usize, 0), scene.count());
}

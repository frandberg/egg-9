//! Copying entities out of a scene and pasting them into one, as text: the clipboard holds a scene
//! file of the copied entities (`editor/CLAUDE.md`, the clipboard), of either kind of scene — the
//! store's type is each call's first argument. Pasted entities are copies under fresh uuids
//! (`insertCopies`).

const std = @import("std");
const engine = @import("egg-9");

const EntityUuid = engine.asset.EntityUuid;
const Scene2D = engine.scene2d.Scene2D;

/// What `writeFragment` fails with: an entity listed twice, and what a scene's save refuses.
pub const WriteError = engine.scene.storage.PutError || error{ FloatNotFinite, InvalidUtf8, TagEmpty };

/// The entities `uuids` of `scene` as a scene file, zero-terminated for the system clipboard. Caller
/// owns it.
pub fn writeFragment(comptime Scene: type, allocator: std.mem.Allocator, scene: *const Scene, uuids: []const EntityUuid) WriteError![:0]u8 {
    var copied = Scene.init(allocator);
    defer copied.deinit();
    for (uuids) |uuid| try copied.put(uuid, scene.entity(uuid) orelse continue);
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    copied.save(&out.writer, null) catch |err| switch (err) {
        // Written into memory: a write that fails is out of memory.
        error.WriteFailed => return error.OutOfMemory,
        else => |e| return e,
    };
    return out.toOwnedSliceSentinel(0);
}

/// What a paste added: each copy's fresh uuid, and the uuid of the entity it copies — as the fragment
/// holds it, one for one.
pub const Pasted = struct {
    originals: []EntityUuid,
    copies: []EntityUuid,

    pub fn deinit(self: Pasted, allocator: std.mem.Allocator) void {
        allocator.free(self.originals);
        allocator.free(self.copies);
    }
};

/// Add the entities a fragment holds to `scene` under fresh uuids, and return those uuids with the
/// originals they copy. Caller owns both, in `scene`'s allocator.
pub fn paste(comptime Scene: type, scene: *Scene, random: std.Random, text: []const u8, diagnostics: ?*engine.scene.storage.Diagnostics) (engine.scene.storage.LoadError || engine.scene.storage.PutError)!Pasted {
    var pasted = try Scene.parse(scene.allocator, text, diagnostics);
    defer pasted.deinit();
    // `insertCopies` makes its copies in the fragment's order, so the two line up.
    const originals = try scene.allocator.dupe(EntityUuid, pasted.uuids());
    errdefer scene.allocator.free(originals);
    return .{ .originals = originals, .copies = try scene.insertCopies(random, &pasted) };
}

fn testUuid(n: u8) EntityUuid {
    return EntityUuid.fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

test "copied entities paste back as copies: the same values under fresh uuids" {
    const gpa = std.testing.allocator;
    var scene = Scene2D.init(gpa);
    defer scene.deinit();
    try scene.put(testUuid(1), .{ .transform = .{ .position = .{ .x = 3, .y = 0, .z = 0 } }, .tag = try .fromText("crate") });
    try scene.put(testUuid(2), .{ .tag = try .fromText("bush") });
    try scene.put(testUuid(3), .{ .tag = try .fromText("not me") });

    const text = try writeFragment(Scene2D, gpa, &scene, &.{ testUuid(1), testUuid(2) });
    defer gpa.free(text);

    var prng = std.Random.DefaultPrng.init(9);
    const pasted = try paste(Scene2D, &scene, prng.random(), text, null);
    defer pasted.deinit(gpa);
    try std.testing.expectEqual(@as(usize, 2), pasted.copies.len);
    try std.testing.expectEqual(@as(usize, 5), scene.count());
    // Each copy beside the original it copies, which is what a duplicate joins collections by.
    for (pasted.copies, pasted.originals, [_]u8{ 1, 2 }) |copy, original, expected| {
        try std.testing.expect(original.eql(testUuid(expected)));
        try std.testing.expect(!copy.eql(original));
        try std.testing.expect(engine.scene.storage.eql(Scene2D.Entity, scene.entity(original).?, scene.entity(copy).?));
    }
}

test "text that is not a scene is refused, and changes nothing" {
    const gpa = std.testing.allocator;
    var scene = Scene2D.init(gpa);
    defer scene.deinit();
    var prng = std.Random.DefaultPrng.init(9);
    try std.testing.expectError(error.SceneFileUnrecognized, paste(Scene2D, &scene, prng.random(), "{\"hello\":1}", null));
    try std.testing.expectEqual(@as(usize, 0), scene.count());
}

test "a 3D scene's entities paste back as copies, a tag kept free" {
    const Scene3D = engine.scene3d.Scene3D;
    const gpa = std.testing.allocator;
    var scene = Scene3D.init(gpa);
    defer scene.deinit();
    try scene.put(testUuid(1), .{ .tag = try .fromText("pillar"), .transform = .{ .position = .{ .x = 4, .y = 0, .z = 4 } } });
    const text = try writeFragment(Scene3D, gpa, &scene, &.{testUuid(1)});
    defer gpa.free(text);
    var prng = std.Random.DefaultPrng.init(9);
    const pasted = try paste(Scene3D, &scene, prng.random(), text, null);
    defer pasted.deinit(gpa);
    try std.testing.expectEqual(@as(usize, 2), scene.count());
    try std.testing.expect(engine.scene.storage.eql(Scene3D.Entity, scene.entity(testUuid(1)).?, scene.entity(pasted.copies[0]).?));
    @import("tags.zig").freeCopies(Scene3D, &scene, pasted.copies);
    try std.testing.expectEqualStrings("pillar_2", scene.constGet(pasted.copies[0], .tag).?.text());
    // A 2D fragment is no 3D scene.
    var flat = Scene2D.init(gpa);
    defer flat.deinit();
    try flat.put(testUuid(5), .{});
    const flat_text = try writeFragment(Scene2D, gpa, &flat, &.{testUuid(5)});
    defer gpa.free(flat_text);
    try std.testing.expectError(error.SceneOfAnotherKind, paste(Scene3D, &scene, prng.random(), flat_text, null));
}

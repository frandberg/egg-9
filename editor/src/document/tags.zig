//! Keeping a scene's tags one entity's each. A tag is the constant a game finds its entity by
//! (`asset_names.<scene>_entities`), so two entities tagged alike are a scene the build refuses
//! (`asset.scene.findTagConflicts`). Every way the editor adds an entity takes a free tag: a drop takes
//! the asset's name, a paste or a duplicate its original's, each numbered past what is taken.
//!
//! The rule itself is asked of the engine: whose a tag is (`engine.scene.findTagOwner`), and, before
//! saving, what conflicts (`engine.scene.findTagConflicts`).

const std = @import("std");
const engine = @import("egg-9");

const Scene2D = engine.scene2d.Scene2D;
const Tag = engine.scene.Tag;
const EntityUuid = engine.asset.EntityUuid;

/// `wanted` as an entity may take it: `wanted` itself — cut to a tag's length — while no other entity
/// has it, else its stem — `wanted` without a trailing `_<number>` — numbered from 2, the first free.
/// `self` is the entity being tagged, whose own tag does not count as taken. Cut to fit, never
/// refused; an empty `wanted` is `entity`.
pub fn free(comptime Scene: type, scene: *const Scene, wanted: []const u8, self: ?EntityUuid) Tag {
    const tag = if (wanted.len == 0) "entity" else wanted;
    // A name longer than a tag is cut before it is numbered: numbered only when the cut is taken.
    const fitted = cut(tag, Tag.capacity);
    if (!isTaken(Scene, scene, fitted, self)) {
        if (Tag.fromText(fitted)) |fits| return fits else |_| {}
    }
    const base = stem(tag);
    var buffer: [Tag.capacity]u8 = undefined;
    var number: u32 = 2;
    while (true) : (number += 1) {
        var digits: [12]u8 = undefined;
        const tail = std.fmt.bufPrint(&digits, "_{d}", .{number}) catch unreachable;
        const head = cut(base, buffer.len - tail.len);
        const candidate = std.fmt.bufPrint(&buffer, "{s}{s}", .{ head, tail }) catch unreachable;
        if (!isTaken(Scene, scene, candidate, self)) return Tag.fromText(candidate) catch unreachable;
    }
}

/// Give each of `copies` that shares its tag with another entity a free one — what a paste or a
/// duplicate leaves, since a copy is tagged as its original. One at a time, so two copies of one
/// original take two numbers.
pub fn freeCopies(comptime Scene: type, scene: *Scene, copies: []const EntityUuid) void {
    for (copies) |uuid| {
        const tag = scene.get(uuid, .tag) orelse continue;
        if (!isTaken(Scene, scene, tag.text(), uuid)) continue;
        tag.* = free(Scene, scene, tag.text(), uuid);
    }
}

fn isTaken(comptime Scene: type, scene: *const Scene, tag: []const u8, self: ?EntityUuid) bool {
    return engine.scene.findTagOwner(Scene, scene, tag, self) != null;
}

/// `tag` without a trailing `_<number>`: what `crate_2`'s copy is numbered from.
fn stem(tag: []const u8) []const u8 {
    const underscore = std.mem.lastIndexOfScalar(u8, tag, '_') orelse return tag;
    const number = tag[underscore + 1 ..];
    if (number.len == 0 or underscore == 0) return tag;
    for (number) |char| if (!std.ascii.isDigit(char)) return tag;
    return tag[0..underscore];
}

/// At most `limit` bytes of `text`, never splitting a UTF-8 character.
fn cut(text: []const u8, limit: usize) []const u8 {
    if (text.len <= limit) return text;
    var end = limit;
    while (end > 0 and (text[end] & 0xc0) == 0x80) end -= 1;
    return text[0..end];
}

fn testUuid(n: u8) EntityUuid {
    return .fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

test "a free tag is the tag itself, then its stem numbered past what is taken" {
    var scene: Scene2D = .init(std.testing.allocator);
    defer scene.deinit();
    try std.testing.expectEqualStrings("crate", free(Scene2D, &scene, "crate", null).text());
    try scene.put(testUuid(1), .{ .tag = try .fromText("crate") });
    try scene.put(testUuid(2), .{ .tag = try .fromText("crate_2") });
    try std.testing.expectEqualStrings("crate_3", free(Scene2D, &scene, "crate", null).text());
    // A copy of `crate_2` is numbered from `crate`, not `crate_2_2`.
    try std.testing.expectEqualStrings("crate_3", free(Scene2D, &scene, "crate_2", null).text());
    // An entity's own tag is not taken from it.
    try std.testing.expectEqualStrings("crate_2", free(Scene2D, &scene, "crate_2", testUuid(2)).text());
}

test "copies sharing a tag are each numbered, and a tag no other entity has is kept" {
    var scene: Scene2D = .init(std.testing.allocator);
    defer scene.deinit();
    try scene.put(testUuid(1), .{ .tag = try .fromText("coin_1") });
    try scene.put(testUuid(2), .{ .tag = try .fromText("coin_1") });
    try scene.put(testUuid(3), .{ .tag = try .fromText("coin_1") });
    try scene.put(testUuid(4), .{ .tag = try .fromText("saw") });
    freeCopies(Scene2D, &scene, &.{ testUuid(2), testUuid(3), testUuid(4) });
    try std.testing.expectEqualStrings("coin_1", scene.get(testUuid(1), .tag).?.text());
    try std.testing.expectEqualStrings("coin_2", scene.get(testUuid(2), .tag).?.text());
    try std.testing.expectEqualStrings("coin_3", scene.get(testUuid(3), .tag).?.text());
    try std.testing.expectEqualStrings("saw", scene.get(testUuid(4), .tag).?.text());
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectEqual(@as(usize, 0), (try engine.scene.findTagConflicts(engine.scene2d.Scene2D, arena.allocator(), &scene)).len);
}

test "a long tag is cut to make room for its number, and never mid-character" {
    var scene: Scene2D = .init(std.testing.allocator);
    defer scene.deinit();
    // 29 bytes, a two-byte character, one more: 32, at capacity — and a cut to 30, room for `_2`,
    // would land inside the character.
    const long: []const u8 = &(@as([Tag.capacity - 3]u8, @splat('a')) ++ "éb".*);
    try scene.put(testUuid(1), .{ .tag = try .fromText(long) });
    const numbered = free(Scene2D, &scene, long, null);
    try std.testing.expect(std.unicode.utf8ValidateSlice(numbered.text()));
    try std.testing.expect(std.mem.endsWith(u8, numbered.text(), "_2"));
    try std.testing.expect(numbered.text().len <= Tag.capacity);
}

test "a name longer than a tag is cut to fit, and numbered only once the cut is taken" {
    var scene: Scene2D = .init(std.testing.allocator);
    defer scene.deinit();
    // A file's name, as a texture dropped from the Assets panel is named: longer than a tag holds.
    const name = "monarkfjaril-en-livfull-symbol-for-forvandling_632498-24128";
    const first = free(Scene2D, &scene, name, null);
    try std.testing.expectEqualStrings(name[0..Tag.capacity], first.text());
    try scene.put(testUuid(1), .{ .tag = first });
    const second = free(Scene2D, &scene, name, null);
    try std.testing.expect(std.mem.endsWith(u8, second.text(), "_2"));
    try std.testing.expect(second.text().len <= Tag.capacity);
}

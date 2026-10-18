//! Keeping a scene's names one entity's each. An entity's name is its tag — the constant a game finds
//! it by (`asset_names.<scene>_entities`) — so two entities named alike are a scene the build refuses
//! (`asset.scene.nameProblem`). Every way the editor adds an entity takes a free name: a drop takes the
//! asset's name, a paste or a duplicate its original's, each numbered past what is taken.
//!
//! The editor's, not the engine's: naming what a person adds is editing behaviour. The rule itself is
//! the format's, checked before saving (`engine.authoring.nameProblem`).

const std = @import("std");
const engine = @import("egg-9");

const Scene = engine.authoring.Scene;
const Name = engine.scene.Name;
const EntityUuid = engine.asset.EntityUuid;

/// `wanted` as an entity may take it: `wanted` itself while no other entity has it, else its stem —
/// `wanted` without a trailing `_<number>` — numbered from 2, the first free. `self` is the entity
/// being named, whose own name does not count as taken. Cut to fit, never refused; an empty `wanted`
/// is `entity`.
pub fn free(scene: *const Scene, wanted: []const u8, self: ?EntityUuid) Name {
    const name = if (wanted.len == 0) "entity" else wanted;
    if (!taken(scene, name, self)) {
        if (Name.fromText(name)) |fits| return fits else |_| {}
    }
    const base = stem(name);
    var buffer: [Name.capacity]u8 = undefined;
    var number: u32 = 2;
    while (true) : (number += 1) {
        var digits: [12]u8 = undefined;
        const tail = std.fmt.bufPrint(&digits, "_{d}", .{number}) catch unreachable;
        const head = cut(base, buffer.len - tail.len);
        const candidate = std.fmt.bufPrint(&buffer, "{s}{s}", .{ head, tail }) catch unreachable;
        if (!taken(scene, candidate, self)) return Name.fromText(candidate) catch unreachable;
    }
}

/// Give each of `copies` that shares its name with another entity a free one — what a paste or a
/// duplicate leaves, since a copy is named as its original. One at a time, so two copies of one
/// original take two numbers.
pub fn freeCopies(scene: *Scene, copies: []const EntityUuid) void {
    for (copies) |uuid| {
        const name = scene.get(uuid, .name) orelse continue;
        if (!taken(scene, name.text(), uuid)) continue;
        name.* = free(scene, name.text(), uuid);
    }
}

/// Whether `name` would be a second entity's: some entity but `self` has it.
pub fn taken(scene: *const Scene, name: []const u8, self: ?EntityUuid) bool {
    var named = scene.constQuery(&.{.name});
    while (named.next()) |entity| {
        if (self) |own| if (entity.uuid.eql(own)) continue;
        if (std.mem.eql(u8, entity.name.text(), name)) return true;
    }
    return false;
}

/// `name` without a trailing `_<number>`: what `crate_2`'s copy is numbered from.
fn stem(name: []const u8) []const u8 {
    const underscore = std.mem.lastIndexOfScalar(u8, name, '_') orelse return name;
    const number = name[underscore + 1 ..];
    if (number.len == 0 or underscore == 0) return name;
    for (number) |char| if (!std.ascii.isDigit(char)) return name;
    return name[0..underscore];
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

test "a free name is the name itself, then its stem numbered past what is taken" {
    var scene: Scene = .init(std.testing.allocator);
    defer scene.deinit();
    try std.testing.expectEqualStrings("crate", free(&scene, "crate", null).text());
    try scene.put(testUuid(1), .{ .name = try .fromText("crate") });
    try scene.put(testUuid(2), .{ .name = try .fromText("crate_2") });
    try std.testing.expectEqualStrings("crate_3", free(&scene, "crate", null).text());
    // A copy of `crate_2` is numbered from `crate`, not `crate_2_2`.
    try std.testing.expectEqualStrings("crate_3", free(&scene, "crate_2", null).text());
    // An entity's own name is not taken from it.
    try std.testing.expectEqualStrings("crate_2", free(&scene, "crate_2", testUuid(2)).text());
}

test "copies sharing a name are each numbered, and a name no other entity has is kept" {
    var scene: Scene = .init(std.testing.allocator);
    defer scene.deinit();
    try scene.put(testUuid(1), .{ .name = try .fromText("coin_1") });
    try scene.put(testUuid(2), .{ .name = try .fromText("coin_1") });
    try scene.put(testUuid(3), .{ .name = try .fromText("coin_1") });
    try scene.put(testUuid(4), .{ .name = try .fromText("saw") });
    freeCopies(&scene, &.{ testUuid(2), testUuid(3), testUuid(4) });
    try std.testing.expectEqualStrings("coin_1", scene.get(testUuid(1), .name).?.text());
    try std.testing.expectEqualStrings("coin_2", scene.get(testUuid(2), .name).?.text());
    try std.testing.expectEqualStrings("coin_3", scene.get(testUuid(3), .name).?.text());
    try std.testing.expectEqualStrings("saw", scene.get(testUuid(4), .name).?.text());
    try std.testing.expectEqual(@as(?engine.authoring.NameProblem, null), try engine.authoring.nameProblem(std.testing.allocator, &scene));
}

test "a long name is cut to make room for its number, and never mid-character" {
    var scene: Scene = .init(std.testing.allocator);
    defer scene.deinit();
    // 29 bytes, a two-byte character, one more: 32, at capacity — and a cut to 30, room for `_2`,
    // would land inside the character.
    const long: []const u8 = &(@as([Name.capacity - 3]u8, @splat('a')) ++ "éb".*);
    try scene.put(testUuid(1), .{ .name = try .fromText(long) });
    const numbered = free(&scene, long, null);
    try std.testing.expect(std.unicode.utf8ValidateSlice(numbered.text()));
    try std.testing.expect(std.mem.endsWith(u8, numbered.text(), "_2"));
    try std.testing.expect(numbered.text().len <= Name.capacity);
}

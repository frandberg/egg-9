//! A scene: authored entities in the JSON format the engine defines, copied verbatim as its own
//! artifact.
//!
//! **What is here is the envelope, and the entities' tags — never their components.** The format's
//! name and version are here so both sides see one definition: `engine.scene.storage` writes them and
//! checks them through `checkEnvelope`, and the build reads them, with the entities' uuids and tags,
//! to generate a constant per tagged entity (`readEntityTags`) — and, from a prefab file, per named
//! prefab entity (`readPrefabEntityNames`). That is all the build reads. What a
//! component holds is the engine's to say (`src/assets/CLAUDE.md`); a malformed component fails at
//! `Scene.parse`, where `Diagnostics` names the field and the entity.

const std = @import("std");
const envelope = @import("envelope.zig");

/// What `registry.json` stores for a scene: where its collections file is, if it has one
/// (`Collections`), relative to the registry's directory as every source path is.
pub const MetaData = struct {
    collections: ?[]const u8 = null,
};

/// The `"format"` every scene file carries, so a file that is merely JSON is rejected by name.
pub const format_name = "egg9.scene";
/// The format's version. The components themselves are not versioned here — they evolve through
/// component and field names and defaults, which is what the engine's missing/unknown rules are for.
pub const format_version = 2;

/// The component an entity's tag is stored under, which the build makes a constant of. `engine.scene`
/// checks at compile time that its `Tag` component has this key, and `engine.scene.storage` refuses an
/// empty one under it, where text becomes a tag.
pub const tag_component = "tag";

/// The component that makes an entity an override entry — not an entity of its own, and untagged.
/// `engine.scene` checks at compile time that its `OverrideEntry` component has this key.
pub const override_component = "override_entry";

/// A tagged entity, as its scene file writes it: its tag, and its uuid as text.
pub const Tagged = struct {
    tag: []const u8,
    uuid: []const u8,
};

pub const EnvelopeError = error{ NotASceneFile, UnsupportedSceneVersion, SceneMalformed };

/// The entities of the scene file `root`, once its envelope is checked: an object naming this format,
/// a version that is this format's, and an `entities` array. The one statement of the envelope, which
/// the build (`readEntityTags`) and `engine.scene.storage` both read through.
///
/// A version is read whether the JSON was parsed with numbers or with numbers as strings: missing, or
/// not an integer, it is not this format's envelope (`error.NotASceneFile`); an integer that is not
/// `format_version` is `error.UnsupportedSceneVersion` (`envelope.checkEnvelope`).
pub fn checkEnvelope(root: std.json.Value) EnvelopeError![]const std.json.Value {
    const object = envelope.checkEnvelope(root, format_name, format_version) catch |err| return switch (err) {
        error.OtherFormat => error.NotASceneFile,
        error.UnsupportedVersion => error.UnsupportedSceneVersion,
    };
    const entities = object.get("entities") orelse return error.SceneMalformed;
    if (entities != .array) return error.SceneMalformed;
    return entities.array.items;
}

pub const ReadError = EnvelopeError || std.mem.Allocator.Error || error{ EmptyTag, UntaggedEntity };

/// Every entity in a scene file with its tag, in file order. Reads the envelope, each entity's uuid and
/// its `tag_component`, nothing else. Every entity of a scene has a tag — it is what code and an editor
/// know it by — so one without is `error.UntaggedEntity`, and an empty one `error.EmptyTag`; an
/// override entry is not an entity and is skipped. Everything returned is in `arena`.
pub fn readEntityTags(arena: std.mem.Allocator, bytes: []const u8) ReadError![]const Tagged {
    return readTagged(arena, bytes, .fail);
}

/// Every named entity in a prefab file, in file order: its tag is its name in the prefab. The root
/// and override entries have none and are skipped; an empty name is `error.EmptyTag`. Which other rules
/// a prefab keeps is `engine.scene`'s, checked where it is read. Everything returned is in `arena`.
pub fn readPrefabEntityNames(arena: std.mem.Allocator, bytes: []const u8) ReadError![]const Tagged {
    return readTagged(arena, bytes, .skip);
}

fn readTagged(arena: std.mem.Allocator, bytes: []const u8, comptime untagged: enum { fail, skip }) ReadError![]const Tagged {
    const root = std.json.parseFromSliceLeaky(std.json.Value, arena, bytes, .{}) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.SceneMalformed,
    };
    var tagged: std.ArrayList(Tagged) = .empty;
    for (try checkEnvelope(root)) |entity| {
        if (entity != .object) return error.SceneMalformed;
        const uuid = entity.object.get("uuid") orelse return error.SceneMalformed;
        if (uuid != .string) return error.SceneMalformed;
        const components = entity.object.get("components") orelse switch (untagged) {
            .fail => return error.UntaggedEntity,
            .skip => continue,
        };
        if (components != .object) return error.SceneMalformed;
        if (components.object.get(override_component) != null) continue;
        const tag = components.object.get(tag_component) orelse switch (untagged) {
            .fail => return error.UntaggedEntity,
            .skip => continue,
        };
        if (tag != .string) return error.SceneMalformed;
        if (tag.string.len == 0) return error.EmptyTag;
        try tagged.append(arena, .{ .tag = tag.string, .uuid = uuid.string });
    }
    return tagged.items;
}

/// A tag more than one entity has: the tag, and every entity using it, by index into what was checked,
/// in order. A value rather than an error, which carries no payload, so whoever reports it can name
/// every entity.
pub const TagConflict = struct {
    tag: []const u8,
    entities: []const usize,
};

/// Every tag more than one entity has, in order of each tag's first use — the one statement of the
/// rule that a tag is one entity's, as an asset's registry name is one asset's. The build applies it to
/// a scene file, `engine.scene` to a scene in memory. Quadratic, which a scene's few hundred tags do
/// not notice. Everything returned is in `arena`.
pub fn findTagConflicts(arena: std.mem.Allocator, tags: []const []const u8) std.mem.Allocator.Error![]const TagConflict {
    var conflicts: std.ArrayList(TagConflict) = .empty;
    outer: for (tags, 0..) |tag, i| {
        for (tags[0..i]) |earlier| if (std.mem.eql(u8, tag, earlier)) continue :outer;
        var users: std.ArrayList(usize) = .empty;
        for (tags[i..], i..) |later, j| if (std.mem.eql(u8, tag, later)) try users.append(arena, j);
        if (users.items.len > 1) try conflicts.append(arena, .{ .tag = tag, .entities = users.items });
    }
    return conflicts.items;
}

test "a scene's entities are read with their tags in file order, and an untagged one is refused" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const tagged = try readEntityTags(arena.allocator(),
        \\{"format": "egg9.scene", "version": 2, "entities": [
        \\  {"uuid": "11111111-1111-4111-8111-111111111111", "components": {"tag": "player", "transform": {}}},
        \\  {"uuid": "33333333-3333-4333-8333-333333333333", "components": {"tag": "saw"}}
        \\]}
    );
    try std.testing.expectError(error.UntaggedEntity, readEntityTags(arena.allocator(),
        \\{"format": "egg9.scene", "version": 2, "entities": [
        \\  {"uuid": "11111111-1111-4111-8111-111111111111", "components": {"tag": "player", "transform": {}}},
        \\  {"uuid": "22222222-2222-4222-8222-222222222222", "components": {"transform": {}}}
        \\]}
    ));
    try std.testing.expectEqual(@as(usize, 2), tagged.len);
    try std.testing.expectEqualStrings("player", tagged[0].tag);
    try std.testing.expectEqualStrings("11111111-1111-4111-8111-111111111111", tagged[0].uuid);
    try std.testing.expectEqualStrings("saw", tagged[1].tag);
    try std.testing.expectEqualStrings("33333333-3333-4333-8333-333333333333", tagged[1].uuid);
}

test "an override entry is no entity of a scene, and a prefab's entities are read by name, its root and entries skipped" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const scene = try readEntityTags(arena.allocator(),
        \\{"format": "egg9.scene", "version": 2, "entities": [
        \\  {"uuid": "11111111-1111-4111-8111-111111111111", "components": {"tag": "lamp", "prefab": "44444444-4444-4444-8444-444444444444"}},
        \\  {"uuid": "22222222-2222-4222-8222-222222222222", "components": {"override_entry": {}, "light": {}}}
        \\]}
    );
    try std.testing.expectEqual(@as(usize, 1), scene.len);
    const prefab = try readPrefabEntityNames(arena.allocator(),
        \\{"format": "egg9.scene", "version": 2, "entities": [
        \\  {"uuid": "11111111-1111-4111-8111-111111111111", "components": {}},
        \\  {"uuid": "22222222-2222-4222-8222-222222222222", "components": {"tag": "glow", "parent": "11111111-1111-4111-8111-111111111111"}},
        \\  {"uuid": "33333333-3333-4333-8333-333333333333", "components": {"override_entry": {}, "tag": "not a name"}}
        \\]}
    );
    try std.testing.expectEqual(@as(usize, 1), prefab.len);
    try std.testing.expectEqualStrings("glow", prefab[0].tag);
    try std.testing.expectEqualStrings("22222222-2222-4222-8222-222222222222", prefab[0].uuid);
}

test "an empty tag is refused where it is read" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.EmptyTag, readEntityTags(arena.allocator(),
        \\{"format": "egg9.scene", "version": 2, "entities": [
        \\  {"uuid": "11111111-1111-4111-8111-111111111111", "components": {"tag": ""}}
        \\]}
    ));
    // A prefab entity's name is its tag, and as empty refused.
    try std.testing.expectError(error.EmptyTag, readPrefabEntityNames(arena.allocator(),
        \\{"format": "egg9.scene", "version": 2, "entities": [
        \\  {"uuid": "11111111-1111-4111-8111-111111111111", "components": {}},
        \\  {"uuid": "22222222-2222-4222-8222-222222222222", "components": {"tag": "", "parent": "11111111-1111-4111-8111-111111111111"}}
        \\]}
    ));
}

test "the envelope is checked the same whether numbers were parsed or kept as text" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const cases = [_]struct { bytes: []const u8, expected: EnvelopeError!usize }{
        .{ .bytes = "{\"format\": \"egg9.scene\", \"version\": 2, \"entities\": [{}]}", .expected = 1 },
        .{ .bytes = "{\"format\": \"egg9.tilemap\", \"version\": 2, \"entities\": []}", .expected = error.NotASceneFile },
        .{ .bytes = "{\"format\": \"egg9.scene\", \"entities\": []}", .expected = error.NotASceneFile },
        .{ .bytes = "{\"format\": \"egg9.scene\", \"version\": 2.5, \"entities\": []}", .expected = error.NotASceneFile },
        .{ .bytes = "{\"format\": \"egg9.scene\", \"version\": 1, \"entities\": []}", .expected = error.UnsupportedSceneVersion },
        .{ .bytes = "{\"format\": \"egg9.scene\", \"version\": 2, \"entities\": {}}", .expected = error.SceneMalformed },
        .{ .bytes = "[]", .expected = error.NotASceneFile },
    };
    for (cases) |case| {
        for ([_]bool{ true, false }) |parse_numbers| {
            const root = try std.json.parseFromSliceLeaky(std.json.Value, arena.allocator(), case.bytes, .{ .parse_numbers = parse_numbers });
            const got: EnvelopeError!usize = if (checkEnvelope(root)) |items| items.len else |err| err;
            try std.testing.expectEqual(case.expected, got);
        }
    }
}

test "every tag used more than once is found, with every entity using it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectEqual(@as(usize, 0), (try findTagConflicts(arena.allocator(), &.{ "player", "coin_1", "coin_2" })).len);
    const conflicts = try findTagConflicts(arena.allocator(), &.{ "saw", "coin", "player", "coin", "saw", "coin" });
    try std.testing.expectEqual(@as(usize, 2), conflicts.len);
    try std.testing.expectEqualStrings("saw", conflicts[0].tag);
    try std.testing.expectEqualSlices(usize, &.{ 0, 4 }, conflicts[0].entities);
    try std.testing.expectEqualStrings("coin", conflicts[1].tag);
    try std.testing.expectEqualSlices(usize, &.{ 1, 3, 5 }, conflicts[1].entities);
}

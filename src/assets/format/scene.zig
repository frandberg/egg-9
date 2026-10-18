//! A scene: authored entities in the JSON format `engine.scene` defines, copied verbatim as its own
//! artifact.
//!
//! **The metadata is empty, deliberately.** Adding a field later is cheap; removing one breaks every
//! existing registry, since `Registry.parse` rejects unknown fields — so nothing goes in until
//! something reads it.
//!
//! **What is here is the envelope, and the entities' names — never their components.** The format's
//! name and version are here so the one definition of them is one both sides can see: `engine.scene`
//! writes and checks them, and the build reads them, with the entities' uuids and names, to generate a
//! constant per named entity (`entityNames`). That is all the build reads. What a component holds is
//! `engine.scene`'s to say — this directory cannot import it (it is pure `std`, and that module needs
//! `utils`), and restating it here would make a second definition. A malformed component fails at
//! `Scene.parse`, where `Diagnostics` names the field and the entity.

const std = @import("std");

pub const MetaData = struct {};

/// The `"format"` every scene file carries, so a file that is merely JSON is rejected by name.
pub const format_name = "egg9.scene";
/// The format's version: 2 since entities became components. The components themselves are not
/// versioned here — they evolve through component and field names and defaults, which is what
/// `engine.scene`'s missing/unknown rules are for.
pub const format_version = 2;

/// The component an entity's name is stored under: its tag, which the build makes a constant of.
/// `engine.authoring` checks at compile time that its `Name` component has this key.
pub const name_component = "name";

/// A named entity, as its scene file writes it: its name, and its uuid as text.
pub const Named = struct {
    name: []const u8,
    uuid: []const u8,
};

pub const EnvelopeError = error{ NotASceneFile, UnsupportedSceneVersion, SceneMalformed };

/// Every named entity in a scene file, in file order; an entity with no name has no constant and is
/// left out. Reads the envelope, each entity's uuid and its `name_component`, nothing else. Everything
/// returned is in `arena`.
pub fn entityNames(arena: std.mem.Allocator, bytes: []const u8) (EnvelopeError || std.mem.Allocator.Error)![]const Named {
    const root = std.json.parseFromSliceLeaky(std.json.Value, arena, bytes, .{}) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.SceneMalformed,
    };
    if (root != .object) return error.NotASceneFile;
    const format = root.object.get("format") orelse return error.NotASceneFile;
    if (format != .string or !std.mem.eql(u8, format.string, format_name)) return error.NotASceneFile;
    const version = root.object.get("version") orelse return error.NotASceneFile;
    if (version != .integer or version.integer != format_version) return error.UnsupportedSceneVersion;
    const entities = root.object.get("entities") orelse return error.SceneMalformed;
    if (entities != .array) return error.SceneMalformed;

    var named: std.ArrayList(Named) = .empty;
    for (entities.array.items) |entity| {
        if (entity != .object) return error.SceneMalformed;
        const uuid = entity.object.get("uuid") orelse return error.SceneMalformed;
        if (uuid != .string) return error.SceneMalformed;
        const components = entity.object.get("components") orelse continue;
        if (components != .object) return error.SceneMalformed;
        const name = components.object.get(name_component) orelse continue;
        if (name != .string) return error.SceneMalformed;
        try named.append(arena, .{ .name = name.string, .uuid = uuid.string });
    }
    return named.items;
}

/// What is wrong with a scene's names, by index into what was checked.
pub const NameProblem = union(enum) {
    /// A name that is empty: there is no constant to make of it.
    empty: usize,
    /// The first two entities sharing a name, earlier first: a name is one entity's, as an asset's
    /// registry name is one asset's.
    duplicate: struct { first: usize, second: usize },
};

/// The first thing wrong with `names`, or `null` when every name is one entity's and none is empty.
/// The one statement of the rule: the build applies it to a scene file, `engine.authoring` to a scene
/// in memory. Quadratic, which a scene's few hundred names do not notice, and allocation-free.
pub fn nameProblem(names: []const []const u8) ?NameProblem {
    for (names, 0..) |name, i| {
        if (name.len == 0) return .{ .empty = i };
        for (names[0..i], 0..) |earlier, j| {
            if (std.mem.eql(u8, name, earlier)) return .{ .duplicate = .{ .first = j, .second = i } };
        }
    }
    return null;
}

test "a scene's named entities are read in file order, and an unnamed one is left out" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const named = try entityNames(arena.allocator(),
        \\{"format": "egg9.scene", "version": 2, "entities": [
        \\  {"uuid": "11111111-1111-4111-8111-111111111111", "components": {"name": "player", "transform": {}}},
        \\  {"uuid": "22222222-2222-4222-8222-222222222222", "components": {"transform": {}}},
        \\  {"uuid": "33333333-3333-4333-8333-333333333333", "components": {"name": "saw"}}
        \\]}
    );
    try std.testing.expectEqual(@as(usize, 2), named.len);
    try std.testing.expectEqualStrings("player", named[0].name);
    try std.testing.expectEqualStrings("11111111-1111-4111-8111-111111111111", named[0].uuid);
    try std.testing.expectEqualStrings("saw", named[1].name);
    try std.testing.expectEqualStrings("33333333-3333-4333-8333-333333333333", named[1].uuid);
}

test "a file that is not a scene of this version is refused by name" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.NotASceneFile, entityNames(arena.allocator(),
        \\{"format": "egg9.tilemap", "version": 2, "entities": []}
    ));
    try std.testing.expectError(error.UnsupportedSceneVersion, entityNames(arena.allocator(),
        \\{"format": "egg9.scene", "version": 1, "entities": []}
    ));
}

test "a name used twice is found, naming both entities, and so is an empty one" {
    try std.testing.expectEqual(@as(?NameProblem, null), nameProblem(&.{ "player", "coin_1", "coin_2" }));
    const duplicate = nameProblem(&.{ "player", "coin", "saw", "coin" }) orelse return error.TestExpectedProblem;
    try std.testing.expectEqual(@as(usize, 1), duplicate.duplicate.first);
    try std.testing.expectEqual(@as(usize, 3), duplicate.duplicate.second);
    const empty = nameProblem(&.{ "player", "" }) orelse return error.TestExpectedProblem;
    try std.testing.expectEqual(@as(usize, 1), empty.empty);
}

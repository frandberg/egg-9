//! A scene's collections: named, ordered lists of its entities — every coin of a level — so code can
//! treat them as one (the generated `<scene>_collections`) and still name each by its tag. A file of
//! its own beside its scene, `{"format":"egg9.collections","version":1,"collections":[{"name",
//! "entities":[<uuid>…]}]}`, named in the scene's registry entry (`scene.MetaData.collections`).
//!
//! **Authoring data only**: the build generates names from it and an editor keeps it in step with
//! its scene; nothing loads it at run time, and the scene file and `engine.scene2d.Scene2D` know nothing
//! of it. The order of collections and of each one's entities is the authored order, and an entity may
//! be in any number of them.

const std = @import("std");
const envelope = @import("envelope.zig");
const isUuidText = @import("uuid_text.zig").isUuidText;

const Collections = @This();

/// The `"format"` a collections file carries.
pub const format_name = "egg9.collections";
pub const format_version = 1;

collections: []const Collection,

/// One collection: its name — a Zig identifier, what the generated array is called — and its
/// entities' uuids as text, in order.
pub const Collection = struct {
    name: []const u8,
    entities: []const []const u8,
};

/// What makes a set of collections unusable, and where: a value rather than an error, so whoever
/// reports it names the collection and the entity.
pub const Problem = struct {
    /// Index into `collections`.
    collection: usize,
    /// Index into that collection's `entities`, for a problem with one.
    entity: ?usize = null,
    kind: Kind,

    pub const Kind = enum {
        /// Not a Zig identifier, so no constant can be named by it — an empty name among them.
        name_invalid,
        /// A name an earlier collection has.
        name_taken,
        /// An entity that is not a version-4 uuid.
        entity_not_uuid,
        /// An entity the collection has earlier.
        entity_repeated,
    };
};

/// The file as written, every string owned by `allocator` — pass an arena. Its envelope is checked by
/// name (`error.CollectionsFileUnrecognized`, `error.CollectionsVersionUnsupported`) and its shape by
/// `std.json`, but not its content: whoever reads it says what it does with a problem
/// (`findProblem`) — the build names it and fails, an editor drops what it cannot keep.
/// What `parse` fails with: the JSON, and a file of another format or version.
pub const ParseError = std.json.ParseError(std.json.Scanner) || std.json.ParseFromValueError || error{ CollectionsFileUnrecognized, CollectionsVersionUnsupported };

/// What `validate` refuses.
pub const ValidateError = error{ CollectionNameInvalid, CollectionNameTaken, CollectionEntityNotUuid, CollectionEntityRepeated };

pub fn parse(allocator: std.mem.Allocator, bytes: []const u8) ParseError!Collections {
    const root = try std.json.parseFromSliceLeaky(std.json.Value, allocator, bytes, .{});
    _ = envelope.checkEnvelope(root, format_name, format_version) catch |err| return switch (err) {
        error.OtherFormat => error.CollectionsFileUnrecognized,
        error.VersionUnsupported => error.CollectionsVersionUnsupported,
    };
    const File = struct { collections: []const Collection };
    const file = try std.json.parseFromValueLeaky(File, allocator, root, .{ .ignore_unknown_fields = true });
    return .{ .collections = file.collections };
}

/// The first problem, in collection order, or `null` for collections that are whole.
pub fn findProblem(self: Collections) ?Problem {
    for (self.collections, 0..) |collection, index| {
        if (!std.zig.isValidId(collection.name)) return .{ .collection = index, .kind = .name_invalid };
        for (self.collections[0..index]) |earlier| {
            if (std.mem.eql(u8, earlier.name, collection.name)) return .{ .collection = index, .kind = .name_taken };
        }
        for (collection.entities, 0..) |entity, at| {
            if (!isUuidText(entity)) return .{ .collection = index, .entity = at, .kind = .entity_not_uuid };
            for (collection.entities[0..at]) |earlier| {
                if (std.ascii.eqlIgnoreCase(earlier, entity)) return .{ .collection = index, .entity = at, .kind = .entity_repeated };
            }
        }
    }
    return null;
}

/// `findProblem` as an error: `error.CollectionNameInvalid`, `CollectionNameTaken`,
/// `CollectionEntityNotUuid`, `CollectionEntityRepeated`.
pub fn validate(self: Collections) ValidateError!void {
    const problem = self.findProblem() orelse return;
    return switch (problem.kind) {
        .name_invalid => error.CollectionNameInvalid,
        .name_taken => error.CollectionNameTaken,
        .entity_not_uuid => error.CollectionEntityNotUuid,
        .entity_repeated => error.CollectionEntityRepeated,
    };
}

/// The file, in the shape `parse` reads, one entity per line — so adding, removing or moving one is a
/// one-line diff. Does not flush.
pub fn write(self: Collections, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    try writer.print("{{\n  \"format\": \"{s}\",\n  \"version\": {d},\n  \"collections\": [", .{ format_name, format_version });
    for (self.collections, 0..) |collection, index| {
        try writer.writeAll(if (index == 0) "\n" else ",\n");
        try writer.writeAll("    {\n      \"name\": ");
        try std.json.Stringify.encodeJsonString(collection.name, .{}, writer);
        try writer.writeAll(",\n      \"entities\": [");
        for (collection.entities, 0..) |entity, at| {
            try writer.writeAll(if (at == 0) "\n        " else ",\n        ");
            try std.json.Stringify.encodeJsonString(entity, .{}, writer);
        }
        try writer.writeAll(if (collection.entities.len == 0) "]\n    }" else "\n      ]\n    }");
    }
    try writer.writeAll(if (self.collections.len == 0) "]\n}\n" else "\n  ]\n}\n");
}

const test_file =
    \\{
    \\  "format": "egg9.collections",
    \\  "version": 1,
    \\  "collections": [
    \\    {
    \\      "name": "coins",
    \\      "entities": [
    \\        "8e77f352-1c4e-4d0a-9b1e-0123456789ab",
    \\        "11111111-1111-4111-8111-111111111111"
    \\      ]
    \\    },
    \\    {
    \\      "name": "empty",
    \\      "entities": []
    \\    }
    \\  ]
    \\}
    \\
;

test "collections are read in their authored order and written back to the same bytes" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const read = try parse(arena.allocator(), test_file);
    try std.testing.expectEqual(@as(usize, 2), read.collections.len);
    try std.testing.expectEqualStrings("coins", read.collections[0].name);
    try std.testing.expectEqualStrings("11111111-1111-4111-8111-111111111111", read.collections[0].entities[1]);
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try read.write(&out.writer);
    try std.testing.expectEqualStrings(test_file, out.written());
}

test "a file of no collections writes and reads back" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try (Collections{ .collections = &.{} }).write(&out.writer);
    try std.testing.expectEqual(@as(usize, 0), (try parse(arena.allocator(), out.written())).collections.len);
}

test "each problem is found where it is: a bad or taken name, an entity not a uuid or listed twice" {
    const a = "8e77f352-1c4e-4d0a-9b1e-0123456789ab";
    const b = "11111111-1111-4111-8111-111111111111";
    const cases = [_]struct { collections: []const Collection, expected: ?Problem }{
        .{ .collections = &.{.{ .name = "coins", .entities = &.{ a, b } }}, .expected = null },
        .{ .collections = &.{.{ .name = "two words", .entities = &.{} }}, .expected = .{ .collection = 0, .kind = .name_invalid } },
        .{ .collections = &.{.{ .name = "", .entities = &.{} }}, .expected = .{ .collection = 0, .kind = .name_invalid } },
        .{ .collections = &.{ .{ .name = "coins", .entities = &.{} }, .{ .name = "coins", .entities = &.{} } }, .expected = .{ .collection = 1, .kind = .name_taken } },
        .{ .collections = &.{.{ .name = "coins", .entities = &.{ a, "not-a-uuid" } }}, .expected = .{ .collection = 0, .entity = 1, .kind = .entity_not_uuid } },
        .{ .collections = &.{.{ .name = "coins", .entities = &.{ a, b, a } }}, .expected = .{ .collection = 0, .entity = 2, .kind = .entity_repeated } },
    };
    for (cases) |case| try std.testing.expectEqual(case.expected, (Collections{ .collections = case.collections }).findProblem());
    // `validate` refuses each kind by its own error.
    try std.testing.expectError(error.CollectionNameInvalid, (Collections{ .collections = cases[1].collections }).validate());
    try std.testing.expectError(error.CollectionNameTaken, (Collections{ .collections = cases[3].collections }).validate());
    try std.testing.expectError(error.CollectionEntityNotUuid, (Collections{ .collections = cases[4].collections }).validate());
    try std.testing.expectError(error.CollectionEntityRepeated, (Collections{ .collections = cases[5].collections }).validate());
    // The same entity in two collections is no problem.
    try std.testing.expectEqual(@as(?Problem, null), (Collections{ .collections = &.{ .{ .name = "coins", .entities = &.{a} }, .{ .name = "pickups", .entities = &.{a} } } }).findProblem());
}

test "another format or version is refused by name" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.CollectionsFileUnrecognized, parse(arena.allocator(), "{\"format\": \"egg9.scene2d\", \"version\": 1, \"collections\": []}"));
    try std.testing.expectError(error.CollectionsVersionUnsupported, parse(arena.allocator(), "{\"format\": \"egg9.collections\", \"version\": 9, \"collections\": []}"));
}

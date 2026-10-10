//! Scenes: a container for a game's own entity type, and a JSON format to save and load it.
//!
//! The engine never decides what an entity is. A game's `Entity` can be a fat struct, a
//! `union(enum)` of kinds, or a struct with a `kind` union inside it; `EntityStore(Entity)` holds any
//! of them, and `save`/`load` walk the type by reflection, so a game writes no serialization code.
//! What a game *can* declare is which fields are runtime-only — see `serialize.zig`.
//!
//! **Identity lives in the store, not in the entity.** The game passes around `EntityHandle`s:
//! generational indices, so a lookup is an array index plus a generation check, and a handle whose
//! entity was destroyed misses rather than aliasing whatever reused its slot. Each entity also has a
//! persistent `EntityUuid` that the store keeps beside it. Nothing in the game needs to read it; it
//! exists so that saving the same scene twice writes the same ids, which is what keeps scene files
//! diffable and what anything referring to an entity from outside the file will key on.

const std = @import("std");
const utils = @import("utils");

pub const EntityStore = @import("entity_store.zig").EntityStore;
pub const serialize = @import("serialize.zig");
/// Where a `save` or `load` failed: the field path and the entity. Pass one to either to find out.
pub const Diagnostics = serialize.Diagnostics;

/// An entity's identity on disk. Kept by the store for the entity's whole life.
pub const EntityUuid = utils.Uuid(.entity);

/// How a game refers to an entity at runtime, including from a field of another entity.
///
/// Not generic over the store's entity type, deliberately: a game's `Entity` holds
/// `?EntityHandle` fields to point at other entities, and a handle type parameterised on `Entity`
/// would make that definition refer to itself. One store per entity type is the expected shape, so
/// nothing is lost by the handle not knowing which.
pub const EntityHandle = struct {
    index: u32,
    generation: u32,

    pub fn eql(lhs: EntityHandle, rhs: EntityHandle) bool {
        return lhs.index == rhs.index and lhs.generation == rhs.generation;
    }
};

/// The `"format"` every scene file carries, so a file that is merely JSON is rejected by name.
pub const format_name = "egg9.scene";
/// The engine's format version. A game's own schema is not versioned here — it evolves through
/// field names and defaults, which is what `load`'s missing/unknown field rules are for.
pub const format_version = 1;

pub const SaveError = serialize.WriteError || std.mem.Allocator.Error;

/// Write every entity in `store` as a scene file. Does not flush `writer`.
///
/// Entities are written **sorted by uuid**, not in slot order. Slot order changes with every
/// destroy and create, so writing it would make re-saving an unchanged scene rewrite the file; sorted,
/// a load followed by a save is byte-identical.
pub fn save(
    comptime Entity: type,
    store: *const EntityStore(Entity),
    writer: *std.Io.Writer,
    diagnostics: ?*Diagnostics,
) SaveError!void {
    const Ordered = struct {
        uuid: EntityUuid,
        index: u32,

        fn lessThan(_: void, lhs: @This(), rhs: @This()) bool {
            return lhs.uuid.value < rhs.uuid.value;
        }
    };

    const ordered = try store.allocator.alloc(Ordered, store.count());
    defer store.allocator.free(ordered);
    var filled: usize = 0;
    var it = store.constIterator();
    while (it.next()) |entry| : (filled += 1) {
        ordered[filled] = .{ .uuid = entry.uuid, .index = entry.handle.index };
    }
    std.mem.sort(Ordered, ordered, {}, Ordered.lessThan);

    var jws: std.json.Stringify = .{ .writer = writer, .options = .{ .whitespace = .indent_2 } };
    try jws.beginObject();
    try jws.objectField("format");
    try jws.write(format_name);
    try jws.objectField("version");
    try jws.write(format_version);
    try jws.objectField("entities");
    try jws.beginArray();
    for (ordered) |item| {
        try jws.beginObject();
        try jws.objectField("uuid");
        try jws.write(item.uuid);
        try jws.objectField("data");
        if (diagnostics) |d| d.entity = item.uuid;
        try serialize.writeValue(Entity, "data", store.slots.items[item.index].entity, &jws, store.references(), diagnostics);
        try jws.endObject();
    }
    try jws.endArray();
    try jws.endObject();
}

/// Read a scene file into `store`, which must be empty.
///
/// Two passes, because an entity may refer to one that appears later in the file: the first gives
/// every uuid a slot, the second reads each entity's fields, by which point every handle a field
/// could name already exists.
///
/// **Any error leaves the store empty.** A scene is loaded whole or not at all — a half-loaded one
/// would hold slots whose entities were never written.
///
/// Loading into a non-empty store is `error.StoreNotEmpty` rather than a merge: merging scenes has to
/// decide what a uuid collision means, and that is a feature to design, not a side effect of this.
pub fn load(
    comptime Entity: type,
    store: *EntityStore(Entity),
    allocator: std.mem.Allocator,
    reader: *std.Io.Reader,
    diagnostics: ?*Diagnostics,
) !void {
    if (store.count() != 0) return error.StoreNotEmpty;

    var arena_state = std.heap.ArenaAllocator.init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var json_reader = std.json.Reader.init(arena, reader);
    // Numbers stay strings until `readValue` knows the field's type, so an `f32` is parsed as an
    // `f32` and a `u64` as a `u64` — never through an `f64`, which would round both.
    const root = try std.json.parseFromTokenSourceLeaky(std.json.Value, arena, &json_reader, .{ .parse_numbers = false });

    const document = switch (root) {
        .object => |object| object,
        else => return error.NotASceneFile,
    };
    const format = document.get("format") orelse return error.NotASceneFile;
    if (format != .string or !std.mem.eql(u8, format.string, format_name)) return error.NotASceneFile;
    const version = document.get("version") orelse return error.NotASceneFile;
    if (version != .number_string or (std.fmt.parseInt(u32, version.number_string, 10) catch return error.NotASceneFile) != format_version) {
        return error.UnsupportedSceneVersion;
    }
    const entities = switch (document.get("entities") orelse return error.NotASceneFile) {
        .array => |array| array.items,
        else => return error.NotASceneFile,
    };

    errdefer store.clear();

    for (entities) |item| {
        if (item != .object) return error.NotASceneFile;
        const uuid = try readUuid(item.object);
        // The entity is written in the second pass; until then the slot only holds the identity.
        _ = try store.createWithUuid(uuid, undefined);
    }

    for (entities) |item| {
        const uuid = try readUuid(item.object);
        if (diagnostics) |d| d.entity = uuid;
        const data = item.object.get("data") orelse return error.MissingField;
        const entity = store.get(store.handleOf(uuid).?).?;
        entity.* = try serialize.readValue(Entity, "data", arena, data, store.references(), diagnostics);
    }
}

fn readUuid(object: std.json.ObjectMap) !EntityUuid {
    const value = object.get("uuid") orelse return error.MissingField;
    if (value != .string) return error.InvalidEntityUuid;
    return EntityUuid.parse(value.string) catch error.InvalidEntityUuid;
}

test {
    _ = @import("entity_store.zig");
    _ = @import("serialize.zig");
    _ = @import("scene_test.zig");
}

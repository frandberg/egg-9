//! An entity's **game components**: the plain-data structs a game declares for its entities (a node's
//! kind and charges, a mob's health), held in a scene or prefab file beside the engine's components
//! under one engine component, `game`, as JSON keyed by each component's name:
//!
//! ```json
//! "game": { "node": { "kind": "rock", "charges": 3 }, "health": { "current": 10, "max": 10 } }
//! ```
//!
//! The engine, its tools and the editor are built without the game, so they cannot know its types:
//! **here they are opaque**, each component kept as the JSON it was read as — its key order, its
//! numbers' text — and written back as it is. The game reads them typed in its live world
//! (`World2D.With`), and an editor edits them from a description of the game's types its library
//! gives (`asset.game_components`). What a game component means is the game's: the engine stores,
//! copies, merges and removes them, and never acts on them.
//!
//! **Stored inline**, as compact JSON text in a buffer of `capacity` bytes, so the component stays a
//! plain value like every other — copied by a `memcpy` into an undo snapshot, a clipboard or a
//! prefab's instance — and an entity holding more than fits is refused with `error.CapacityExceeded`
//! where it would overflow, never cut short. Bulk data belongs in an asset, as a tilemap's cells are.
//!
//! **An entity referring to another does so by its `EntityUuid`**, a string in the JSON. A set of
//! entities copied under fresh uuids (`Store.insertCopies`) remaps each such string naming one of
//! them, as it remaps the engine's own references (`remapEntityUuids`).

const std = @import("std");
const asset = @import("asset");
const math = @import("math");
const utils = @import("utils");

const EntityUuid = asset.EntityUuid;

const GameComponents = @This();

/// The most bytes of compact JSON one entity's game components take, all of them together.
pub const capacity = 1024;

/// The members of a JSON object, compact — `"node":{"kind":"rock"},"health":{…}` — without its
/// braces; empty for an entity with none. Every byte past `len` is zero, so two values holding the
/// same components are equal byte for byte.
bytes: [capacity]u8 = @splat(0),
len: std.math.IntFittingRange(0, capacity) = 0,

/// What changing one fails with: more than `capacity` bytes in all.
pub const Error = error{CapacityExceeded};

/// One game component: its name, as the file keys it, and its value as compact JSON.
pub const Member = struct {
    name: []const u8,
    json: []const u8,
};

/// Each game component, in the order the file holds them.
pub fn iterator(self: *const GameComponents) Iterator {
    return .{ .text = self.text() };
}

pub const Iterator = struct {
    text: []const u8,
    index: usize = 0,

    pub fn next(it: *Iterator) ?Member {
        if (it.index >= it.text.len) return null;
        const found = readMember(it.text, it.index);
        it.index = found.end + 1;
        return found.member;
    }
};

/// How many game components it holds.
pub fn count(self: *const GameComponents) usize {
    var it = self.iterator();
    var n: usize = 0;
    while (it.next()) |_| n += 1;
    return n;
}

/// The game component `name`'s value as compact JSON, or `null` when it has none.
pub fn find(self: *const GameComponents, name: []const u8) ?[]const u8 {
    var it = self.iterator();
    while (it.next()) |member| if (std.mem.eql(u8, member.name, name)) return member.json;
    return null;
}

/// Give it the game component `name`, as `json` — compact, valid JSON, as `std.json` writes it —
/// replacing the one it has where it stands, or added after the rest.
pub fn put(self: *GameComponents, name: []const u8, json: []const u8) Error!void {
    var result: GameComponents = .{};
    var replaced = false;
    var it = self.iterator();
    while (it.next()) |member| {
        if (std.mem.eql(u8, member.name, name)) {
            try result.append(name, json);
            replaced = true;
        } else try result.append(member.name, member.json);
    }
    if (!replaced) try result.append(name, json);
    self.* = result;
}

/// Take the game component `name` out. Whether it had one.
pub fn remove(self: *GameComponents, name: []const u8) bool {
    var result: GameComponents = .{};
    var removed = false;
    var it = self.iterator();
    while (it.next()) |member| {
        if (std.mem.eql(u8, member.name, name)) {
            removed = true;
        } else {
            // Never more than it held.
            result.append(member.name, member.json) catch unreachable;
        }
    }
    self.* = result;
    return removed;
}

/// `below`'s game components with each `above` has put over it, whole, and `above`'s others after
/// them: a prefab's root and its instance's own (`scene2d.resolve`), an override entry over what it
/// overrides. One game component overridden leaves the rest the prefab's.
pub fn merge(below: GameComponents, above: GameComponents) Error!GameComponents {
    var result: GameComponents = .{};
    var it = below.iterator();
    while (it.next()) |member| try result.append(member.name, above.find(member.name) orelse member.json);
    var over = above.iterator();
    while (over.next()) |member| if (below.find(member.name) == null) try result.append(member.name, member.json);
    return result;
}

/// The members, without the object's braces.
fn text(self: *const GameComponents) []const u8 {
    return self.bytes[0..self.len];
}

/// `"name":json` after what it holds. The name is written as a JSON string, escaped.
fn append(self: *GameComponents, name: []const u8, json: []const u8) Error!void {
    var writer: std.Io.Writer = .fixed(self.bytes[self.len..]);
    if (self.len != 0) writer.writeByte(',') catch return error.CapacityExceeded;
    std.json.Stringify.encodeJsonString(name, .{}, &writer) catch return error.CapacityExceeded;
    writer.writeByte(':') catch return error.CapacityExceeded;
    writer.writeAll(json) catch return error.CapacityExceeded;
    self.len += @intCast(writer.end);
}

/// The member starting at `start` in compact members, and the index just past it: the name's string,
/// then a colon, then one value.
fn readMember(members: []const u8, start: usize) struct { member: Member, end: usize } {
    const name_end = skipString(members, start);
    const value_start = name_end + 1;
    const value_end = skipValue(members, value_start);
    return .{
        .member = .{ .name = members[start + 1 .. name_end - 1], .json = members[value_start..value_end] },
        .end = value_end,
    };
}

/// The index past the JSON string starting at `start`'s quote.
fn skipString(json: []const u8, start: usize) usize {
    var i = start + 1;
    while (json[i] != '"') : (i += 1) {
        if (json[i] == '\\') i += 1;
    }
    return i + 1;
}

/// The index past the compact JSON value starting at `start`: up to the comma or the end of the
/// members at the depth it began.
fn skipValue(json: []const u8, start: usize) usize {
    var depth: usize = 0;
    var i = start;
    while (i < json.len) {
        switch (json[i]) {
            '"' => {
                i = skipString(json, i);
                continue;
            },
            '{', '[' => depth += 1,
            '}', ']' => depth -= 1,
            ',' => if (depth == 0) return i,
            else => {},
        }
        i += 1;
    }
    return i;
}

/// Every string in it naming an entity `renamed` has an entry for rewritten to name its copy, and the
/// rest left alone: what copying a set of entities under fresh uuids does to the references inside it
/// (`Store.insertCopies`). A uuid's text is always the same length, so each is rewritten in place.
pub fn remapEntityUuids(self: *GameComponents, renamed: *const std.AutoHashMapUnmanaged(EntityUuid, EntityUuid)) void {
    const members = self.bytes[0..self.len];
    var i: usize = 0;
    while (i < members.len) {
        if (members[i] != '"') {
            i += 1;
            continue;
        }
        const end = skipString(members, i);
        const content = members[i + 1 .. end - 1];
        if (content.len == 36) {
            if (EntityUuid.parse(content)) |uuid| {
                if (renamed.get(uuid)) |copy| {
                    var buffer: [36]u8 = undefined;
                    @memcpy(content, copy.toString(&buffer));
                }
            } else |_| {}
        }
        i = end;
    }
}

/// Written as the JSON object it holds, each value as read, laid out as the writer lays out the rest.
pub fn jsonStringify(self: GameComponents, jws: *std.json.Stringify) std.json.Stringify.Error!void {
    var object: [capacity + 2]u8 = undefined;
    const whole = std.fmt.bufPrint(&object, "{{{s}}}", .{self.text()}) catch unreachable;
    // What the scanner allocates — its nesting and an escaped string's text — is bounded by the text.
    var scratch: [4 * capacity]u8 = undefined;
    var fixed: std.heap.FixedBufferAllocator = .init(&scratch);
    var scanner: std.json.Scanner = .initCompleteInput(fixed.allocator(), whole);
    // Which open containers are objects, by depth: a value in one is followed by a key. Each level
    // takes at least two bytes of the text, so it is never deeper than half of it.
    var objects: std.StaticBitSet(capacity / 2 + 2) = .empty;
    var depth: usize = 0;
    var key_next = false;
    while (true) {
        // The text is JSON `jsonParseFromValue` or `put` wrote, and fits the scratch.
        const token = scanner.nextAlloc(fixed.allocator(), .alloc_if_needed) catch unreachable;
        switch (token) {
            .object_begin => {
                try jws.beginObject();
                depth += 1;
                objects.set(depth);
                key_next = true;
                continue;
            },
            .object_end => {
                try jws.endObject();
                objects.unset(depth);
                depth -= 1;
            },
            .array_begin => {
                try jws.beginArray();
                depth += 1;
                continue;
            },
            .array_end => {
                try jws.endArray();
                depth -= 1;
            },
            .string, .allocated_string => |string| {
                if (key_next) {
                    try jws.objectField(string);
                    key_next = false;
                    continue;
                }
                try jws.write(string);
            },
            .number, .allocated_number => |number| try jws.print("{s}", .{number}),
            .true => try jws.write(true),
            .false => try jws.write(false),
            .null => try jws.write(null),
            .end_of_document => return,
            else => unreachable,
        }
        // After a value, the next token in an object is a key.
        key_next = objects.isSet(depth);
    }
}

/// Read from a scene file's `game` object: each member kept as compact JSON, its numbers as their
/// text. `error.UnexpectedToken` for anything but an object, `error.CapacityExceeded` past `capacity`.
pub fn jsonParseFromValue(_: std.mem.Allocator, source: std.json.Value, _: std.json.ParseOptions) error{ UnexpectedToken, CapacityExceeded }!GameComponents {
    const object = switch (source) {
        .object => |object| object,
        else => return error.UnexpectedToken,
    };
    var result: GameComponents = .{};
    var json: [capacity]u8 = undefined;
    for (object.keys(), object.values()) |name, value| {
        var writer: std.Io.Writer = .fixed(&json);
        std.json.Stringify.value(value, .{}, &writer) catch return error.CapacityExceeded;
        try result.append(name, writer.buffered());
    }
    return result;
}

/// A game's own components described for a tool built without the game (`asset.game_components`):
/// `Components` is what the game's world declares (`World2D.With`), a struct whose fields are its
/// components, each field's name the key a file holds it under. Each field's kind is known by its type
/// — `math` vectors and `Color`, an asset handle of its kind, an `EntityUuid`, a `BoundedString`, a
/// `BoundedArray`, structs, enums, optionals and plain numbers — and its default is its type's, as a
/// file that leaves it out reads it. What has no widget of its own, a union, is `.other`. Made at
/// compile time; a game's library exports it (`application.library.exportGame`).
pub fn describe(comptime Components: type) []const asset.game_components.Component {
    comptime {
        const info = @typeInfo(Components).@"struct";
        var components: [info.field_names.len]asset.game_components.Component = undefined;
        for (&components, info.field_names, info.field_types) |*component, name, T| {
            component.* = .{ .name = name, .value = describeValue(T, makeDefault(T)) };
        }
        const described = components;
        return &described;
    }
}

const makeDefault = @import("storage/values.zig").makeDefault;

fn describeValue(comptime T: type, comptime default: T) asset.game_components.Value {
    comptime {
        if (T == math.Color) return .{ .color = .{ default.r, default.g, default.b, default.a } };
        if (T == math.Vec2f) return .{ .vector = .{ .len = 2, .default = .{ default.x, default.y, 0, 0 } } };
        if (T == math.Vec3f) return .{ .vector = .{ .len = 3, .default = .{ default.x, default.y, default.z, 0 } } };
        if (T == math.Vec4f) return .{ .vector = .{ .len = 4, .default = .{ default.x, default.y, default.z, default.w } } };
        if (utils.isBoundedString(T)) return .{ .text = .{ .capacity = T.capacity, .default = default.text() } };
        if (utils.isBoundedArray(T)) {
            if (default.len != 0) return .other;
            const child = describeValue(T.Element, makeDefault(T.Element));
            return .{ .list = .{ .child = &child, .capacity = T.capacity } };
        }
        if (utils.isUuid(T)) {
            var buffer: [36]u8 = undefined;
            const uuid_text: [36]u8 = default.toString(&buffer)[0..36].*;
            if (T == EntityUuid) return .{ .entity = &uuid_text };
            const tag = @tagName(T.uuid_tag);
            if (std.mem.endsWith(u8, tag, "_asset")) {
                if (std.meta.stringToEnum(asset.Kind, tag[0 .. tag.len - "_asset".len])) |kind| return .{ .asset = .{ .kind = kind, .default = &uuid_text } };
            }
            return .other;
        }
        switch (@typeInfo(T)) {
            .bool => return .{ .bool = default },
            .int => return .{ .int = .{ .min = std.math.minInt(T), .max = std.math.maxInt(T), .default = default } },
            .float => return .{ .float = default },
            .@"enum" => |info| {
                const names = info.field_names;
                for (names, 0..) |name, index| if (std.mem.eql(u8, name, @tagName(default))) {
                    return .{ .@"enum" = .{ .names = names, .default = index } };
                };
                unreachable;
            },
            .optional => |info| {
                const child = describeValue(info.child, default orelse makeDefault(info.child));
                return .{ .optional = .{ .child = &child, .present = default != null } };
            },
            .@"struct" => |info| {
                if (info.is_tuple) return .other;
                var fields: [info.field_names.len]asset.game_components.Field = undefined;
                for (&fields, info.field_names, info.field_types, info.field_attrs) |*field, name, FieldType, attrs| {
                    field.* = .{
                        .name = name,
                        .value = describeValue(FieldType, @field(default, name)),
                        .required = attrs.defaultValue(FieldType) == null,
                    };
                }
                const described = fields;
                return .{ .@"struct" = &described };
            },
            else => return .other,
        }
    }
}

const storage = @import("storage/storage.zig");
/// A store of the one component, as a scene of either kind holds it.
const TestScene = storage.Store(struct { game: GameComponents }, void, .scene2d);

fn testUuid(n: u8) EntityUuid {
    return .fromInt(0x00000000_0000_4000_8000_000000000000 + @as(u128, n));
}

test "a file's game components are kept as read: their order, their numbers' text, nested values and escapes" {
    const file =
        \\{ "format": "egg9.scene2d", "version": 2, "entities": [ { "uuid": "00000000-0000-4000-8000-000000000001",
        \\  "components": { "game": { "node": { "kind": "rock", "charges": 3 },
        \\    "health": { "max": 10, "current": 1.50 },
        \\    "loot": { "drops": [ { "item": "stick", "odds": 0.25 }, [] ], "say": "a \"quoted\" word", "none": null, "on": true } } } } ] }
    ;
    var first = try TestScene.parse(std.testing.allocator, file, null);
    defer first.deinit();
    const game = first.constGet(testUuid(1), .game).?;
    try std.testing.expectEqual(@as(usize, 3), game.count());
    var it = game.iterator();
    try std.testing.expectEqualStrings("node", it.next().?.name);
    try std.testing.expectEqualStrings("health", it.next().?.name);
    try std.testing.expectEqualStrings("loot", it.next().?.name);
    try std.testing.expectEqualStrings("{\"kind\":\"rock\",\"charges\":3}", game.find("node").?);
    // The text of a number, not a float printed again: 1.50 stays 1.50.
    try std.testing.expectEqualStrings("{\"max\":10,\"current\":1.50}", game.find("health").?);

    // Written and read again, every byte is the same; written again, the same file.
    var written: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer written.deinit();
    try first.save(&written.writer, null);
    var second = try TestScene.parse(std.testing.allocator, written.written(), null);
    defer second.deinit();
    try std.testing.expect(storage.eql(TestScene.Entity, first.entity(testUuid(1)).?, second.entity(testUuid(1)).?));
    var again: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer again.deinit();
    try second.save(&again.writer, null);
    try std.testing.expectEqualStrings(written.written(), again.written());
    // Laid out as the rest of the file is, one key a line.
    try std.testing.expect(std.mem.indexOf(u8, written.written(), "\"charges\": 3") != null);
}

test "a game value that is not an object, or more than fits, is refused where it is" {
    var diagnostics: storage.Diagnostics = .{};
    const not_object =
        \\{ "format": "egg9.scene2d", "version": 2, "entities": [ { "uuid": "00000000-0000-4000-8000-000000000001",
        \\  "components": { "game": [ 1 ] } } ] }
    ;
    try std.testing.expectError(error.UnexpectedToken, TestScene.parse(std.testing.allocator, not_object, &diagnostics));
    try std.testing.expectEqualStrings("components.game", diagnostics.path);

    var long: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer long.deinit();
    try long.writer.writeAll(
        \\{ "format": "egg9.scene2d", "version": 2, "entities": [ { "uuid": "00000000-0000-4000-8000-000000000001",
        \\  "components": { "game": { "note": { "text": "
    );
    try long.writer.splatByteAll('x', capacity);
    try long.writer.writeAll("\" } } } } ] }");
    diagnostics = .{};
    try std.testing.expectError(error.CapacityExceeded, TestScene.parse(std.testing.allocator, long.written(), &diagnostics));
    try std.testing.expectEqualStrings("components.game", diagnostics.path);
}

test "one game component is put in its place, added after the rest, and removed, leaving the same value as never having had it" {
    var game: GameComponents = .{};
    try game.put("node", "{\"kind\":\"tree\"}");
    try game.put("health", "{\"current\":10}");
    const before = game;
    try game.put("node", "{\"kind\":\"rock\",\"charges\":3}");
    var it = game.iterator();
    try std.testing.expectEqualStrings("node", it.next().?.name);
    try std.testing.expectEqualStrings("{\"current\":10}", it.next().?.json);
    try std.testing.expect(it.next() == null);
    try std.testing.expectEqualStrings("{\"kind\":\"rock\",\"charges\":3}", game.find("node").?);

    try game.put("mob", "{\"level\":2,\"home\":{\"x\":1,\"y\":2}}");
    try std.testing.expect(game.remove("mob"));
    try std.testing.expect(!game.remove("mob"));
    try game.put("node", "{\"kind\":\"tree\"}");
    // Equal byte for byte, as a change check and an undo compare it.
    try std.testing.expect(storage.eql(GameComponents, before, game));
    try std.testing.expect(game.find("mob") == null);

    // More than fits is refused, and what it held stays.
    var filler: [capacity]u8 = @splat('1');
    try std.testing.expectError(error.CapacityExceeded, game.put("big", &filler));
    try std.testing.expect(storage.eql(GameComponents, before, game));
}

test "merged, each game component the one above has replaces the one below whole, and the rest stay" {
    var prefab: GameComponents = .{};
    try prefab.put("node", "{\"kind\":\"tree\",\"charges\":3}");
    try prefab.put("health", "{\"current\":10,\"max\":10}");
    var instance: GameComponents = .{};
    try instance.put("health", "{\"current\":4}");
    try instance.put("mob", "{\"level\":2}");
    const whole = try merge(prefab, instance);
    var it = whole.iterator();
    try std.testing.expectEqualStrings("{\"kind\":\"tree\",\"charges\":3}", it.next().?.json);
    // Whole: the override's `max` missing is missing, not the prefab's.
    try std.testing.expectEqualStrings("{\"current\":4}", it.next().?.json);
    try std.testing.expectEqualStrings("mob", it.next().?.name);
    try std.testing.expect(it.next() == null);
}

test "copied with what they name, the game's references follow the copies, and others stay" {
    var source: TestScene = .init(std.testing.allocator);
    defer source.deinit();
    var door: GameComponents = .{};
    var buffer: [36]u8 = undefined;
    var json: [128]u8 = undefined;
    const switch_text = testUuid(2).toString(&buffer);
    try door.put("door", try std.fmt.bufPrint(&json, "{{\"opened_by\":\"{s}\",\"also\":\"00000000-0000-4000-8000-000000000009\"}}", .{switch_text}));
    try source.put(testUuid(1), .{ .game = door });
    try source.put(testUuid(2), .{});

    var into: TestScene = .init(std.testing.allocator);
    defer into.deinit();
    var prng: std.Random.DefaultPrng = .init(1);
    const copies = try into.insertCopies(prng.random(), &source);
    defer std.testing.allocator.free(copies);
    const copied = into.constGet(copies[0], .game).?.find("door").?;
    var expected: [128]u8 = undefined;
    try std.testing.expectEqualStrings(try std.fmt.bufPrint(&expected, "{{\"opened_by\":\"{s}\",\"also\":\"00000000-0000-4000-8000-000000000009\"}}", .{copies[1].toString(&buffer)}), copied);
}

test "a game's components are described by their types, each field with its kind and its default" {
    const Kind = enum { tree, rock };
    const Components = struct {
        node: struct {
            kind: Kind = .rock,
            charges: u8 = 3,
            label: utils.BoundedString(16) = .{},
            home: ?EntityUuid = null,
            icon: asset.TextureHandle = .fromInt(0x59872d1c_8aad_4abd_8757_748038857e51),
            at: math.Vec2f = .{ .x = 1, .y = 2 },
            tint: math.Color = .{ .r = 1, .g = 0, .b = 0, .a = 1 },
            drops: utils.BoundedArray(Kind, 4) = .{},
            shape: union(enum) { round: f32, square: f32 } = .{ .round = 1 },
            rate: f32,
        },
        lit: bool,
    };
    const described = comptime describe(Components);
    try std.testing.expectEqual(@as(usize, 2), described.len);
    try std.testing.expectEqualStrings("node", described[0].name);
    const fields = described[0].value.@"struct";
    try std.testing.expectEqualStrings("kind", fields[0].name);
    try std.testing.expectEqual(@as(usize, 1), fields[0].value.@"enum".default);
    try std.testing.expectEqualStrings("rock", fields[0].value.@"enum".names[1]);
    try std.testing.expectEqual(asset.game_components.Int{ .min = 0, .max = 255, .default = 3 }, fields[1].value.int);
    try std.testing.expect(!fields[1].required);
    try std.testing.expectEqual(@as(usize, 16), fields[2].value.text.capacity);
    try std.testing.expect(!fields[3].value.optional.present);
    try std.testing.expectEqualStrings(asset.game_components.nil_uuid, fields[3].value.optional.child.entity);
    try std.testing.expectEqual(asset.Kind.texture, fields[4].value.asset.kind);
    try std.testing.expectEqualStrings("59872d1c-8aad-4abd-8757-748038857e51", fields[4].value.asset.default);
    try std.testing.expectEqual([4]f32{ 1, 2, 0, 0 }, fields[5].value.vector.default);
    try std.testing.expectEqual(@as(u8, 2), fields[5].value.vector.len);
    try std.testing.expectEqual([4]f32{ 1, 0, 0, 1 }, fields[6].value.color);
    try std.testing.expectEqual(@as(usize, 4), fields[7].value.list.capacity);
    try std.testing.expectEqualStrings("tree", fields[7].value.list.child.@"enum".names[0]);
    try std.testing.expect(fields[8].value == .other);
    try std.testing.expect(fields[9].required);
    try std.testing.expectEqual(@as(f64, 0), fields[9].value.float);
    try std.testing.expect(described[1].value.bool == false);
}

test "what a description says a component starts as is what the game reads it as" {
    // Through the file: the default the description writes, read by the reader the world uses.
    const Node = struct { kind: enum { tree, rock } = .rock, charges: u8 = 3, rate: f32, at: math.Vec2f = .{ .x = 1, .y = 2 } };
    const described = comptime describe(struct { node: Node });
    var buffer: [256]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    var jws: std.json.Stringify = .{ .writer = &writer };
    try asset.game_components.writeDefault(described[0].value, &jws);
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const json = try std.json.parseFromSliceLeaky(std.json.Value, arena.allocator(), writer.buffered(), .{ .parse_numbers = false });
    const read = try storage.readValue(Node, "game.node", arena.allocator(), json, null);
    try std.testing.expectEqual(Node{ .kind = .rock, .charges = 3, .rate = 0, .at = .{ .x = 1, .y = 2 } }, read);
}

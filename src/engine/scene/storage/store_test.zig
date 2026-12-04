//! Scene files end to end: authored entities into a string through `save`, and back through `load`.

const std = @import("std");
const math = @import("math");
const asset = @import("asset");
const utils = @import("utils");
const storage = @import("storage.zig");
const Tag = @import("../tag.zig").Tag;

const testing = std.testing;
const EntityUuid = asset.EntityUuid;

/// A readable, valid v4 uuid ending in `n`, so expected files can be written by hand.
fn uuid(n: u8) EntityUuid {
    return EntityUuid.fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

fn saveToString(comptime Components: type, authored: *const storage.Store(Components, void, .scene2d)) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    errdefer out.deinit();
    try authored.save(&out.writer, null);
    return out.toOwnedSlice();
}

fn loadFromString(comptime Components: type, bytes: []const u8) !storage.Store(Components, void, .scene2d) {
    var reader: std.Io.Reader = .fixed(bytes);
    return storage.Store(Components, void, .scene2d).load(testing.allocator, &reader, null);
}

/// Small enough to write out by hand, and covering what the format has to decide: a default, a union
/// with a `void` variant and a variant holding a reference, and a component an entity may lack.
const Small = struct {
    health: struct { hp: u8, speed: f32 = 1.5 },
    mode: union(enum) {
        idle,
        chase: ?EntityUuid,
    },
    tag: utils.BoundedString(8),
};

const SmallScene = storage.Store(Small, void, .scene2d);

// Entities are added out of uuid order and come out sorted; components come out in declaration order
// whatever order they were added in; the reference is the target's uuid; the `void` variant is `{}`;
// and an entity with no components is still written.
const small_scene =
    \\{
    \\  "format": "egg9.scene2d",
    \\  "version": 2,
    \\  "entities": [
    \\    {
    \\      "uuid": "00000000-0000-4000-8000-000000000001",
    \\      "components": {
    \\        "health": {
    \\          "hp": 3,
    \\          "speed": 0.1
    \\        },
    \\        "mode": {
    \\          "chase": "00000000-0000-4000-8000-000000000002"
    \\        },
    \\        "tag": "boss"
    \\      }
    \\    },
    \\    {
    \\      "uuid": "00000000-0000-4000-8000-000000000002",
    \\      "components": {
    \\        "mode": {
    \\          "idle": {}
    \\        }
    \\      }
    \\    },
    \\    {
    \\      "uuid": "00000000-0000-4000-8000-000000000003",
    \\      "components": {}
    \\    }
    \\  ]
    \\}
;

test "a scene is written in the documented format" {
    var authored = SmallScene.init(testing.allocator);
    defer authored.deinit();

    try authored.put(uuid(3), .{});
    try authored.put(uuid(2), .{ .mode = .idle });
    try authored.put(uuid(1), .{});
    // Added in reverse declaration order, so the file's order can only come from the declaration.
    try authored.add(uuid(1), .tag, try .fromText("boss"));
    try authored.add(uuid(1), .mode, .{ .chase = uuid(2) });
    try authored.add(uuid(1), .health, .{ .hp = 3, .speed = 0.1 });

    const written = try saveToString(Small, &authored);
    defer testing.allocator.free(written);
    try testing.expectEqualStrings(small_scene, written);
}

test "loading then saving a scene reproduces it byte for byte" {
    var authored = try loadFromString(Small, small_scene);
    defer authored.deinit();
    try testing.expectEqual(@as(usize, 3), authored.count());

    const again = try saveToString(Small, &authored);
    defer testing.allocator.free(again);
    try testing.expectEqualStrings(small_scene, again);
}

test "one component of each type: add refuses a second, set replaces, remove takes one out" {
    var authored = SmallScene.init(testing.allocator);
    defer authored.deinit();

    try authored.put(uuid(1), .{ .health = .{ .hp = 1 } });
    try testing.expectError(error.ComponentExists, authored.add(uuid(1), .health, .{ .hp = 2 }));
    try testing.expectEqual(@as(u8, 1), authored.get(uuid(1), .health).?.hp);

    try authored.set(uuid(1), .health, .{ .hp = 2 });
    try testing.expectEqual(@as(u8, 2), authored.get(uuid(1), .health).?.hp);

    try testing.expect(authored.remove(uuid(1), .health));
    try testing.expect(!authored.has(uuid(1), .health));
    try testing.expect(!authored.remove(uuid(1), .health));
    // The entity outlives its last component.
    try testing.expect(authored.contains(uuid(1)));

    try testing.expectError(error.EntityUnknown, authored.add(uuid(9), .health, .{ .hp = 1 }));
    try testing.expectError(error.EntityUnknown, authored.set(uuid(9), .health, .{ .hp = 1 }));
}

test "create mints a uuid, put refuses a duplicate, and destroy takes every component with it" {
    var prng = std.Random.DefaultPrng.init(1);
    var authored = SmallScene.init(testing.allocator);
    defer authored.deinit();

    const made = try authored.create(prng.random(), .{ .health = .{ .hp = 1 }, .mode = .idle, .tag = try .fromText("a") });
    try testing.expectError(error.EntityUuidTaken, authored.put(made, .{ .health = .{ .hp = 2 } }));
    try testing.expectEqual(@as(u8, 1), authored.get(made, .health).?.hp);

    try testing.expect(authored.destroy(made));
    try testing.expect(!authored.contains(made));
    // Every map, not just the entity set: a component left behind would be found by `all` and `query`
    // and saved by nobody.
    try testing.expectEqual(@as(usize, 0), authored.all(.health).uuids.len);
    try testing.expectEqual(@as(usize, 0), authored.all(.mode).uuids.len);
    try testing.expectEqual(@as(usize, 0), authored.all(.tag).uuids.len);
    try testing.expect(!authored.destroy(made));
}

test "a whole entity reads out and writes back as one value" {
    var authored = SmallScene.init(testing.allocator);
    defer authored.deinit();

    const original = SmallScene.Entity{ .health = .{ .hp = 4 }, .mode = .{ .chase = uuid(5) } };
    try authored.put(uuid(1), original);
    const read = authored.entity(uuid(1)).?;
    try testing.expectEqualDeep(original.health, read.health);
    try testing.expectEqualDeep(original.mode, read.mode);
    try testing.expectEqual(null, read.tag);
    try testing.expectEqual(null, authored.entity(uuid(2)));

    // `replace` makes it exactly the value: `mode` goes because the value has none, `tag` arrives.
    try authored.replace(uuid(1), .{ .health = .{ .hp = 9 }, .tag = try .fromText("x") });
    try testing.expectEqual(@as(u8, 9), authored.get(uuid(1), .health).?.hp);
    try testing.expect(!authored.has(uuid(1), .mode));
    try testing.expectEqualStrings("x", authored.get(uuid(1), .tag).?.text());
    try testing.expectError(error.EntityUnknown, authored.replace(uuid(2), .{}));
}

test "a query yields exactly the entities with every wanted component" {
    var authored = SmallScene.init(testing.allocator);
    defer authored.deinit();

    try authored.put(uuid(1), .{ .health = .{ .hp = 1 }, .mode = .idle });
    try authored.put(uuid(2), .{ .health = .{ .hp = 2 } });
    try authored.put(uuid(3), .{ .mode = .idle });
    try authored.put(uuid(4), .{ .health = .{ .hp = 4 }, .mode = .idle, .tag = try .fromText("t") });

    var found: [4]u8 = undefined;
    var n: usize = 0;
    var it = authored.query(&.{ .health, .mode });
    while (it.next()) |item| {
        try testing.expect(item.uuid.eql(uuid(item.health.hp)));
        try testing.expect(item.mode.* == .idle);
        found[n] = item.health.hp;
        n += 1;
    }
    try testing.expectEqualSlices(u8, &.{ 1, 4 }, found[0..n]);

    // The pointers are into the scene: writing through one edits it.
    var edit = authored.query(&.{ .tag, .health });
    edit.next().?.health.hp = 40;
    try testing.expect(edit.next() == null);
    try testing.expectEqual(@as(u8, 40), authored.get(uuid(4), .health).?.hp);
}

test "entities compare by what they hold, not by the undefined tail of a string" {
    var left: SmallScene.Entity = .{ .tag = try .fromText("boss"), .mode = .{ .chase = uuid(2) } };
    var right = left;
    // The same four characters, different garbage past them — what two independently set names have.
    left.tag.?.bytes.buffer[6] = 'x';
    right.tag.?.bytes.buffer[6] = 'y';
    try testing.expect(!std.meta.eql(left, right));
    try testing.expect(storage.eql(SmallScene.Entity, left, right));

    right.mode = .{ .chase = uuid(3) };
    try testing.expect(!storage.eql(SmallScene.Entity, left, right));
    right.mode = .idle;
    try testing.expect(!storage.eql(SmallScene.Entity, left, right));
}

test "copies get fresh uuids, and a reference follows its target only if the target was copied too" {
    var source = SmallScene.init(testing.allocator);
    defer source.deinit();
    // 1 chases 2, which is copied with it; 3 chases 9, which is not.
    try source.put(uuid(1), .{ .mode = .{ .chase = uuid(2) } });
    try source.put(uuid(2), .{ .mode = .idle, .tag = try .fromText("prey") });
    try source.put(uuid(3), .{ .mode = .{ .chase = uuid(9) } });

    var target = SmallScene.init(testing.allocator);
    defer target.deinit();
    var prng = std.Random.DefaultPrng.init(3);
    const copies = try target.insertCopies(prng.random(), &source);
    defer testing.allocator.free(copies);

    try testing.expectEqual(@as(usize, 3), copies.len);
    for (copies, 1..) |copy, n| try testing.expect(!copy.eql(uuid(@intCast(n))));
    try testing.expect(target.get(copies[0], .mode).?.chase.?.eql(copies[1]));
    try testing.expectEqualStrings("prey", target.get(copies[1], .tag).?.text());
    try testing.expect(target.get(copies[2], .mode).?.chase.?.eql(uuid(9)));
}

test "a const query walks a lent scene and yields the same entities, read-only" {
    var authored = SmallScene.init(testing.allocator);
    defer authored.deinit();

    try authored.put(uuid(1), .{ .health = .{ .hp = 1 }, .mode = .idle });
    try authored.put(uuid(2), .{ .health = .{ .hp = 2 } });
    try authored.put(uuid(4), .{ .health = .{ .hp = 4 }, .mode = .idle });

    // How an app is handed the scene it builds from: it may read, not edit.
    const lent: *const SmallScene = &authored;
    var found: [4]u8 = undefined;
    var n: usize = 0;
    var it = lent.constQuery(&.{ .health, .mode });
    while (it.next()) |item| {
        comptime std.debug.assert(@TypeOf(item.health) == *const @FieldType(Small, "health"));
        try testing.expect(item.uuid.eql(uuid(item.health.hp)));
        found[n] = item.health.hp;
        n += 1;
    }
    try testing.expectEqualSlices(u8, &.{ 1, 4 }, found[0..n]);
}

test "a scene walks in uuid order however its entities and components were added" {
    var authored = SmallScene.init(testing.allocator);
    defer authored.deinit();
    // Out of uuid order, as an editor adds them; then a component given to an early entity late, and
    // one set on it, both after the others had theirs.
    for ([_]u8{ 3, 1, 4, 2 }) |n| try authored.put(uuid(n), .{ .health = .{ .hp = n } });
    try authored.add(uuid(4), .tag, try .fromText("four"));
    try authored.add(uuid(2), .tag, try .fromText("two"));
    var first = authored.constQuery(&.{.tag});
    try testing.expectEqualStrings("two", first.next().?.tag.text());
    try authored.replace(uuid(1), .{ .health = .{ .hp = 1 }, .tag = try .fromText("one") });

    var order: [4]u8 = undefined;
    for (authored.uuids(), 0..) |id, index| order[index] = @intCast(id.value & 0xff);
    try testing.expectEqualSlices(u8, &.{ 1, 2, 3, 4 }, &order);
    var tagged: [3][]const u8 = undefined;
    var n: usize = 0;
    var it = authored.constQuery(&.{.tag});
    while (it.next()) |item| : (n += 1) tagged[n] = item.tag.text();
    try testing.expectEqualStrings("one", tagged[0]);
    try testing.expectEqualStrings("two", tagged[1]);
    try testing.expectEqualStrings("four", tagged[2]);
}

test "after a save and a parse, entities are walked in uuid order whatever order they were added in" {
    var authored = SmallScene.init(testing.allocator);
    defer authored.deinit();
    // Out of uuid order, as an editor adds them: each new entity goes on the end.
    for ([_]u8{ 3, 1, 4, 2 }) |n| try authored.put(uuid(n), .{ .health = .{ .hp = n } });

    // What an app building its live world walks — and live entities made in that order break depth
    // ties in that order, so a scene in memory and the same scene loaded from its file must agree,
    // or two sprites at one depth stack differently in each.
    const written = try saveToString(Small, &authored);
    defer testing.allocator.free(written);
    var reloaded = try loadFromString(Small, written);
    defer reloaded.deinit();

    var order: [4]u8 = undefined;
    var n: usize = 0;
    var it = reloaded.constQuery(&.{.health});
    while (it.next()) |item| : (n += 1) order[n] = item.health.hp;
    try testing.expectEqualSlices(u8, &.{ 1, 2, 3, 4 }, order[0..n]);
}

const Team = enum { red, blue };

/// One component with one of every kind of leaf the format supports.
const Fat = struct {
    id_number: u32,
    big: u64,
    offset: i16,
    health: f32 = 100,
    precise: f64,
    alive: bool,
    team: Team,
    transform: math.Transform2D,
    texture: ?asset.TextureHandle,
    no_texture: ?asset.TextureHandle,
    target: ?EntityUuid = null,
    waypoints: [3]math.Vec2f,
    nested: struct { a: u8, b: struct { c: bool } },
};

const FatComponents = struct { fat: Fat, place: math.Transform2D };

test "every supported field kind survives a round trip" {
    var authored = storage.Store(FatComponents, void, .scene2d).init(testing.allocator);
    defer authored.deinit();

    const original = Fat{
        .id_number = 42,
        .big = std.math.maxInt(u64),
        .offset = -300,
        .health = 0.1,
        .precise = 0.1,
        .alive = true,
        .team = .blue,
        .transform = .{ .position = .{ .x = 1.25, .y = -2, .z = 0.5 }, .scale = .{ .x = 3, .y = 4 }, .rotation = 0.3 },
        .texture = try asset.TextureHandle.parse("11111111-2222-4333-8444-555555555555"),
        .no_texture = null,
        .target = uuid(7),
        .waypoints = .{ .{ .x = 1, .y = 2 }, .{ .x = 3, .y = 4 }, .{ .x = 5, .y = 6 } },
        .nested = .{ .a = 9, .b = .{ .c = true } },
    };
    const place = math.Transform2D{ .position = .{ .x = 1, .y = 2, .z = 0.5 }, .rotation = 0.25 };
    try authored.put(uuid(8), .{ .fat = original, .place = place });

    const written = try saveToString(FatComponents, &authored);
    defer testing.allocator.free(written);
    var loaded = try loadFromString(FatComponents, written);
    defer loaded.deinit();

    try testing.expectEqualDeep(original, loaded.get(uuid(8), .fat).?.*);
    try testing.expectEqualDeep(place, loaded.get(uuid(8), .place).?.*);
}

const Kinds = struct {
    kind: union(enum) {
        player: struct { lives: u8 },
        door: struct { locked: bool, opens: ?EntityUuid },
        marker,
    },
};

test "a union component round-trips every variant" {
    var authored = storage.Store(Kinds, void, .scene2d).init(testing.allocator);
    defer authored.deinit();

    try authored.put(uuid(1), .{ .kind = .marker });
    try authored.put(uuid(2), .{ .kind = .{ .player = .{ .lives = 3 } } });
    try authored.put(uuid(3), .{ .kind = .{ .door = .{ .locked = true, .opens = uuid(1) } } });

    const written = try saveToString(Kinds, &authored);
    defer testing.allocator.free(written);
    var loaded = try loadFromString(Kinds, written);
    defer loaded.deinit();

    try testing.expectEqual(@as(usize, 3), loaded.count());
    const column = authored.all(.kind);
    for (column.uuids, column.values) |id, kind| {
        try testing.expectEqualDeep(kind, loaded.get(id, .kind).?.*);
    }
}

const Evolving = struct {
    stats: struct {
        kept: u8,
        added_with_default: u8 = 5,
    },
};

test "a file from an older or newer version of the components still loads" {
    // `removed` is a field the component no longer has; `gone` a component the app no longer has;
    // `added_with_default` a field the file predates.
    var authored = try loadFromString(Evolving,
        \\{"format":"egg9.scene2d","version":2,"entities":[
        \\  {"uuid":"00000000-0000-4000-8000-000000000001","components":{"stats":{"kept":1,"removed":true},"gone":{"x":1}}}
        \\]}
    );
    defer authored.deinit();
    try testing.expectEqual(@as(u8, 1), authored.get(uuid(1), .stats).?.kept);
    try testing.expectEqual(@as(u8, 5), authored.get(uuid(1), .stats).?.added_with_default);
}

test "a transform saved before scale existed loads at scale one" {
    const Placed = struct { place: math.Transform2D };
    var authored = try loadFromString(Placed,
        \\{"format":"egg9.scene2d","version":2,"entities":[
        \\  {"uuid":"00000000-0000-4000-8000-000000000001","components":{"place":{"position":{"x":1,"y":2,"z":0.5},"rotation":0}}}
        \\]}
    );
    defer authored.deinit();
    try testing.expectEqual(math.Vec2f{ .x = 1, .y = 1 }, authored.get(uuid(1), .place).?.scale);
}

test "a missing field with no default fails, and says which component and field" {
    var diagnostics: storage.Diagnostics = .{};
    var reader: std.Io.Reader = .fixed(
        \\{"format":"egg9.scene2d","version":2,"entities":[
        \\  {"uuid":"00000000-0000-4000-8000-000000000001","components":{"stats":{"kept":1}}},
        \\  {"uuid":"00000000-0000-4000-8000-000000000003","components":{"stats":{"added_with_default":1}}}
        \\]}
    );
    // The first entity is already in the scene being built when the second fails; the testing
    // allocator's leak check is what proves a failed load frees it.
    try testing.expectError(error.MissingField, storage.Store(Evolving, void, .scene2d).load(testing.allocator, &reader, &diagnostics));
    try testing.expectEqualStrings("components.stats.kept", diagnostics.path);
    try testing.expect(diagnostics.entity.?.eql(uuid(3)));

    // What `scene2d.load` logs, so a failure in a real file reads as a location rather than a bare
    // error name.
    var line: [128]u8 = undefined;
    try testing.expectEqualStrings(
        "at 'components.stats.kept' in entity 00000000-0000-4000-8000-000000000003",
        try std.fmt.bufPrint(&line, "{f}", .{diagnostics}),
    );
}

test "diagnostics print only what they know" {
    var line: [128]u8 = undefined;
    try testing.expectEqualStrings("", try std.fmt.bufPrint(&line, "{f}", .{storage.Diagnostics{}}));
    try testing.expectEqualStrings("at 'components.x'", try std.fmt.bufPrint(&line, "{f}", .{storage.Diagnostics{ .path = "components.x" }}));
}

test "a uuid that appears twice in a file fails" {
    try testing.expectError(error.EntityUuidTaken, loadFromString(Evolving,
        \\{"format":"egg9.scene2d","version":2,"entities":[
        \\  {"uuid":"00000000-0000-4000-8000-000000000001","components":{}},
        \\  {"uuid":"00000000-0000-4000-8000-000000000001","components":{}}
        \\]}
    ));
}

test "something that is not a scene file of this version is rejected by name" {
    try testing.expectError(error.SceneFileUnrecognized, loadFromString(Evolving, "{\"format\":\"egg9.registry\",\"version\":2,\"entities\":[]}"));
    try testing.expectError(error.SceneFileUnrecognized, loadFromString(Evolving, "[]"));
    // A file of version 1 holds a fat struct per entity under `"data"`; it is refused, never read as components.
    try testing.expectError(error.SceneVersionUnsupported, loadFromString(Evolving, "{\"format\":\"egg9.scene2d\",\"version\":1,\"entities\":[]}"));
    try testing.expectError(error.MissingField, loadFromString(Evolving,
        \\{"format":"egg9.scene2d","version":2,"entities":[{"uuid":"00000000-0000-4000-8000-000000000001","data":{}}]}
    ));
}

const Tagged = struct {
    tag: Tag,
    tags: utils.BoundedArray(u8, 4),
};

test "bounded strings and arrays are written as a string and as only their live items" {
    var authored = storage.Store(Tagged, void, .scene2d).init(testing.allocator);
    defer authored.deinit();

    try authored.put(uuid(1), .{
        .tag = try .fromText("crate"),
        .tags = try .fromSlice(&.{ 7, 9 }),
    });
    const written = try saveToString(Tagged, &authored);
    defer testing.allocator.free(written);
    try testing.expectEqualStrings(
        \\{
        \\  "format": "egg9.scene2d",
        \\  "version": 2,
        \\  "entities": [
        \\    {
        \\      "uuid": "00000000-0000-4000-8000-000000000001",
        \\      "components": {
        \\        "tag": "crate",
        \\        "tags": [
        \\          7,
        \\          9
        \\        ]
        \\      }
        \\    }
        \\  ]
        \\}
    , written);
}

const Waypoint = struct { x: i16, y: i16 };

const Rich = struct {
    label: utils.BoundedString(32),
    links: utils.BoundedArray(EntityUuid, 4),
    route: utils.BoundedArray(Waypoint, 3),
};

test "bounded containers round-trip, including text that needs escaping and references in a list" {
    var authored = storage.Store(Rich, void, .scene2d).init(testing.allocator);
    defer authored.deinit();

    const label = "Ångström \"quoted\" \\ ok";
    try authored.put(uuid(3), .{
        .label = try .fromText(label),
        .links = try .fromSlice(&.{ uuid(2), uuid(1), uuid(2) }),
        .route = try .fromSlice(&.{ .{ .x = 1, .y = -2 }, .{ .x = 300, .y = 4 } }),
    });

    const written = try saveToString(Rich, &authored);
    defer testing.allocator.free(written);
    var loaded = try loadFromString(Rich, written);
    defer loaded.deinit();

    try testing.expectEqualStrings(label, loaded.get(uuid(3), .label).?.text());
    try testing.expect(loaded.get(uuid(3), .links).?.eql(authored.get(uuid(3), .links).?.*));
    try testing.expect(loaded.get(uuid(3), .route).?.eql(authored.get(uuid(3), .route).?.*));
}

test "text or a list longer than the field's capacity fails the load, and says which component" {
    var diagnostics: storage.Diagnostics = .{};
    var reader: std.Io.Reader = .fixed(
        \\{"format":"egg9.scene2d","version":2,"entities":[
        \\  {"uuid":"00000000-0000-4000-8000-000000000001","components":{"tag":"thirty-three bytes is one too many"}}
        \\]}
    );
    try testing.expectError(error.CapacityExceeded, storage.Store(Tagged, void, .scene2d).load(testing.allocator, &reader, &diagnostics));
    try testing.expectEqualStrings("components.tag", diagnostics.path);

    diagnostics = .{};
    reader = .fixed(
        \\{"format":"egg9.scene2d","version":2,"entities":[
        \\  {"uuid":"00000000-0000-4000-8000-000000000001","components":{"tags":[1,2,3,4,5]}}
        \\]}
    );
    try testing.expectError(error.CapacityExceeded, storage.Store(Tagged, void, .scene2d).load(testing.allocator, &reader, &diagnostics));
    try testing.expectEqualStrings("components.tags", diagnostics.path);
}

test "saving text that is not UTF-8 fails, and says which component" {
    var authored = storage.Store(Tagged, void, .scene2d).init(testing.allocator);
    defer authored.deinit();
    try authored.put(uuid(1), .{ .tag = try .fromText("bad \xff byte") });

    var diagnostics: storage.Diagnostics = .{};
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    try testing.expectError(error.InvalidUtf8, authored.save(&out.writer, &diagnostics));
    try testing.expectEqualStrings("components.tag", diagnostics.path);
}

test "an empty tag is refused as a file is read and as one is written, and says which entity" {
    var diagnostics: storage.Diagnostics = .{};
    var reader: std.Io.Reader = .fixed(
        \\{"format":"egg9.scene2d","version":2,"entities":[
        \\  {"uuid":"00000000-0000-4000-8000-000000000001","components":{"tag":""}}
        \\]}
    );
    try testing.expectError(error.TagEmpty, storage.Store(Tagged, void, .scene2d).load(testing.allocator, &reader, &diagnostics));
    try testing.expectEqualStrings("components.tag", diagnostics.path);
    try testing.expect(diagnostics.entity.?.eql(uuid(1)));

    var authored = storage.Store(Tagged, void, .scene2d).init(testing.allocator);
    defer authored.deinit();
    try authored.put(uuid(2), .{ .tag = try .fromText("") });
    diagnostics = .{};
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    try testing.expectError(error.TagEmpty, authored.save(&out.writer, &diagnostics));
    try testing.expectEqualStrings("components.tag", diagnostics.path);
    try testing.expect(diagnostics.entity.?.eql(uuid(2)));
}

test "a cleared store holds nothing, and fills again" {
    var authored = storage.Store(Tagged, void, .scene2d).init(testing.allocator);
    defer authored.deinit();
    try authored.put(uuid(1), .{ .tag = try .fromText("crate") });
    authored.clearRetainingCapacity();
    try testing.expectEqual(@as(usize, 0), authored.count());
    try testing.expect(!authored.has(uuid(1), .tag));
    try authored.put(uuid(1), .{ .tags = try .fromSlice(&.{1}) });
    try testing.expect(!authored.has(uuid(1), .tag));
}

test "a value of the wrong shape fails the load by name: a tag or variant the type lacks, a list of another length, a uuid that is none" {
    const Shaped = struct { side: struct { team: Team }, pair: struct { values: [2]u8 } };
    try testing.expectError(error.InvalidEnumTag, loadFromString(Shaped,
        \\{"format":"egg9.scene2d","version":2,"entities":[
        \\  {"uuid":"00000000-0000-4000-8000-000000000001","components":{"side":{"team":"green"}}}]}
    ));
    try testing.expectError(error.InvalidEnumTag, loadFromString(Kinds,
        \\{"format":"egg9.scene2d","version":2,"entities":[
        \\  {"uuid":"00000000-0000-4000-8000-000000000001","components":{"kind":{"ghost":{}}}}]}
    ));
    try testing.expectError(error.LengthMismatch, loadFromString(Shaped,
        \\{"format":"egg9.scene2d","version":2,"entities":[
        \\  {"uuid":"00000000-0000-4000-8000-000000000001","components":{"pair":{"values":[1,2,3]}}}]}
    ));
    try testing.expectError(error.EntityUuidInvalid, loadFromString(Shaped,
        \\{"format":"egg9.scene2d","version":2,"entities":[{"uuid":"not-a-uuid","components":{}}]}
    ));
}

test "a float that is not finite is refused as it is saved: no JSON number holds it" {
    var authored = SmallScene.init(testing.allocator);
    defer authored.deinit();
    try authored.put(uuid(1), .{ .health = .{ .hp = 1, .speed = std.math.nan(f32) } });
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    try testing.expectError(error.FloatNotFinite, authored.save(&out.writer, null));
}

test "a store writes its own kind of scene, and refuses the other kind's file by name" {
    const Flat = storage.Store(Small, void, .scene2d);
    const Deep = storage.Store(Small, void, .scene3d);
    var flat: Flat = .init(testing.allocator);
    defer flat.deinit();
    var written: std.Io.Writer.Allocating = .init(testing.allocator);
    defer written.deinit();
    try flat.save(&written.writer, null);
    try testing.expect(std.mem.indexOf(u8, written.written(), "\"egg9.scene2d\"") != null);
    try testing.expectError(error.SceneOfAnotherKind, Deep.parse(testing.allocator, written.written(), null));

    var deep: Deep = .init(testing.allocator);
    defer deep.deinit();
    var deep_written: std.Io.Writer.Allocating = .init(testing.allocator);
    defer deep_written.deinit();
    try deep.save(&deep_written.writer, null);
    try testing.expect(std.mem.indexOf(u8, deep_written.written(), "\"egg9.scene3d\"") != null);
    try testing.expectError(error.SceneOfAnotherKind, Flat.parse(testing.allocator, deep_written.written(), null));
    var read = try Deep.parse(testing.allocator, deep_written.written(), null);
    read.deinit();
}

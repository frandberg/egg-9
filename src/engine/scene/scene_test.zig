//! Scene files end to end: entities into a string through `save`, and back through `load`.
//!
//! Their own file rather than beside the code, per the root `CLAUDE.md`'s placement rule: these use
//! nothing private, and each one exercises the store, the walkers and the file format at once.

const std = @import("std");
const math = @import("math");
const asset = @import("asset");
const utils = @import("utils");
const scene = @import("scene.zig");

const testing = std.testing;
const EntityHandle = scene.EntityHandle;
const EntityUuid = scene.EntityUuid;

/// A readable, valid v4 uuid ending in `n`, so expected files can be written by hand.
fn uuid(n: u8) EntityUuid {
    return EntityUuid.fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

fn saveToString(comptime Entity: type, store: *const scene.EntityStore(Entity)) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    errdefer out.deinit();
    try scene.save(Entity, store, &out.writer, null);
    return out.toOwnedSlice();
}

fn loadFromString(comptime Entity: type, store: *scene.EntityStore(Entity), bytes: []const u8) !void {
    var reader: std.Io.Reader = .fixed(bytes);
    try scene.load(Entity, store, testing.allocator, &reader, null);
}

fn testStore(comptime Entity: type, prng: *std.Random.DefaultPrng) scene.EntityStore(Entity) {
    return scene.EntityStore(Entity).init(testing.allocator, prng.random());
}

/// Small enough to write out by hand, and covering what the format has to decide: a default, a
/// union with a `void` variant and a payload variant, a reference, and a transient field.
const Small = struct {
    hp: u8,
    speed: f32 = 1.5,
    mode: union(enum) {
        idle,
        chase: ?EntityHandle,
    },
    cache: u8 = 0,

    pub const scene_transient = .{.cache};
};

// Entities are created out of uuid order and come out sorted, the reference is written as the
// target's uuid, `cache` is absent, and the `void` variant is `{}`.
const small_scene =
    \\{
    \\  "format": "egg9.scene",
    \\  "version": 1,
    \\  "entities": [
    \\    {
    \\      "uuid": "00000000-0000-4000-8000-000000000001",
    \\      "data": {
    \\        "hp": 3,
    \\        "speed": 0.1,
    \\        "mode": {
    \\          "chase": "00000000-0000-4000-8000-000000000002"
    \\        }
    \\      }
    \\    },
    \\    {
    \\      "uuid": "00000000-0000-4000-8000-000000000002",
    \\      "data": {
    \\        "hp": 10,
    \\        "speed": 1.5,
    \\        "mode": {
    \\          "idle": {}
    \\        }
    \\      }
    \\    }
    \\  ]
    \\}
;

test "a scene is written in the documented format" {
    var prng = std.Random.DefaultPrng.init(1);
    var store = testStore(Small, &prng);
    defer store.deinit();

    const second = try store.createWithUuid(uuid(2), .{ .hp = 10, .mode = .idle, .cache = 99 });
    _ = try store.createWithUuid(uuid(1), .{ .hp = 3, .speed = 0.1, .mode = .{ .chase = second } });

    const written = try saveToString(Small, &store);
    defer testing.allocator.free(written);
    try testing.expectEqualStrings(small_scene, written);
}

test "loading then saving a scene reproduces it byte for byte" {
    var prng = std.Random.DefaultPrng.init(1);
    var store = testStore(Small, &prng);
    defer store.deinit();

    try loadFromString(Small, &store, small_scene);
    const again = try saveToString(Small, &store);
    defer testing.allocator.free(again);
    try testing.expectEqualStrings(small_scene, again);
}

test "a transient field is not written, and takes its default on load" {
    var prng = std.Random.DefaultPrng.init(1);
    var store = testStore(Small, &prng);
    defer store.deinit();

    try loadFromString(Small, &store, small_scene);
    // `small_scene` has no `cache` anywhere; the save test above wrote one from `cache = 99`.
    try testing.expectEqual(@as(u8, 0), store.get(store.handleOf(uuid(2)).?).?.cache);
}

const Team = enum { red, blue };

/// A fat entity with one of every kind of leaf the format supports.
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
    target: ?EntityHandle = null,
    waypoints: [3]math.Vec2f,
    nested: struct { a: u8, b: struct { c: bool } },
    velocity: math.Vec2f = .{ .x = 0, .y = 0 },

    pub const scene_transient = .{.velocity};
};

test "every supported field kind survives a round trip, and references point at the same entity" {
    var prng = std.Random.DefaultPrng.init(1);
    var store = testStore(Fat, &prng);
    defer store.deinit();

    const texture = try asset.TextureHandle.parse("11111111-2222-4333-8444-555555555555");
    const target = try store.createWithUuid(uuid(7), std.mem.zeroInit(Fat, .{ .transform = math.Transform2D.identity }));
    const original = Fat{
        .id_number = 42,
        .big = std.math.maxInt(u64),
        .offset = -300,
        .health = 0.1,
        .precise = 0.1,
        .alive = true,
        .team = .blue,
        .transform = .{ .translation = .{ .x = 1.25, .y = -2, .z = 0.5 }, .scale = .{ .x = 3, .y = 4 }, .rotation = 0.3 },
        .texture = texture,
        .no_texture = null,
        .target = target,
        .waypoints = .{ .{ .x = 1, .y = 2 }, .{ .x = 3, .y = 4 }, .{ .x = 5, .y = 6 } },
        .nested = .{ .a = 9, .b = .{ .c = true } },
        .velocity = .{ .x = 8, .y = 8 },
    };
    _ = try store.createWithUuid(uuid(8), original);

    const written = try saveToString(Fat, &store);
    defer testing.allocator.free(written);

    var loaded_store = testStore(Fat, &prng);
    defer loaded_store.deinit();
    try loadFromString(Fat, &loaded_store, written);

    const loaded = loaded_store.get(loaded_store.handleOf(uuid(8)).?).?.*;

    // Handles are per store, so the reference is checked by what it points at, not by value.
    try testing.expect(loaded_store.uuidOf(loaded.target.?).?.eql(uuid(7)));

    var expected = original;
    expected.target = loaded.target;
    expected.velocity = .{ .x = 0, .y = 0 }; // transient: back to its default
    try testing.expectEqualDeep(expected, loaded);
}

const Hybrid = struct {
    position: math.Vec2f,
    kind: union(enum) {
        player: struct { lives: u8 },
        door: struct { locked: bool, opens: ?EntityHandle },
        marker,
    },
};

test "a struct with a kind union round-trips every variant" {
    var prng = std.Random.DefaultPrng.init(1);
    var store = testStore(Hybrid, &prng);
    defer store.deinit();

    const marker = try store.createWithUuid(uuid(1), .{ .position = .{ .x = 0, .y = 0 }, .kind = .marker });
    _ = try store.createWithUuid(uuid(2), .{ .position = .{ .x = 1, .y = 1 }, .kind = .{ .player = .{ .lives = 3 } } });
    _ = try store.createWithUuid(uuid(3), .{ .position = .{ .x = 2, .y = 2 }, .kind = .{ .door = .{ .locked = true, .opens = marker } } });

    const written = try saveToString(Hybrid, &store);
    defer testing.allocator.free(written);
    var loaded = testStore(Hybrid, &prng);
    defer loaded.deinit();
    try loadFromString(Hybrid, &loaded, written);

    try testing.expectEqual(@as(u32, 3), loaded.count());
    try testing.expectEqual(.marker, std.meta.activeTag(loaded.get(loaded.handleOf(uuid(1)).?).?.kind));
    try testing.expectEqual(@as(u8, 3), loaded.get(loaded.handleOf(uuid(2)).?).?.kind.player.lives);
    const door = loaded.get(loaded.handleOf(uuid(3)).?).?.kind.door;
    try testing.expect(door.locked);
    try testing.expect(loaded.uuidOf(door.opens.?).?.eql(uuid(1)));
}

/// An entity that is nothing but a union. Possible because identity lives in the store: there is no
/// id field every variant would otherwise have to repeat.
const Bare = union(enum) {
    rock: struct { mass: f32 },
    spawner: struct { spawns: ?EntityHandle },
};

test "a bare union entity round-trips" {
    var prng = std.Random.DefaultPrng.init(1);
    var store = testStore(Bare, &prng);
    defer store.deinit();

    const rock = try store.createWithUuid(uuid(1), .{ .rock = .{ .mass = 2.5 } });
    _ = try store.createWithUuid(uuid(2), .{ .spawner = .{ .spawns = rock } });

    const written = try saveToString(Bare, &store);
    defer testing.allocator.free(written);
    var loaded = testStore(Bare, &prng);
    defer loaded.deinit();
    try loadFromString(Bare, &loaded, written);

    try testing.expectEqual(@as(f32, 2.5), loaded.get(loaded.handleOf(uuid(1)).?).?.rock.mass);
    const spawns = loaded.get(loaded.handleOf(uuid(2)).?).?.spawner.spawns.?;
    try testing.expect(loaded.uuidOf(spawns).?.eql(uuid(1)));
}

const Linked = struct { next: ?EntityHandle };

/// `{ "uuid": n, "data": { "next": m-or-null } }` for each pair, in the order given.
fn linkedScene(comptime entries: []const struct { u8, ?u8 }) []const u8 {
    comptime var text: []const u8 = "{\"format\":\"egg9.scene\",\"version\":1,\"entities\":[";
    inline for (entries, 0..) |entry, i| {
        if (i > 0) text = text ++ ",";
        text = text ++ std.fmt.comptimePrint("{{\"uuid\":\"00000000-0000-4000-8000-0000000000{x:0>2}\",\"data\":{{\"next\":", .{entry[0]});
        text = text ++ if (entry[1]) |m| std.fmt.comptimePrint("\"00000000-0000-4000-8000-0000000000{x:0>2}\"", .{m}) else "null";
        text = text ++ "}}";
    }
    return text ++ "]}";
}

test "a reference to an entity later in the file resolves" {
    var prng = std.Random.DefaultPrng.init(1);
    var store = testStore(Linked, &prng);
    defer store.deinit();

    try loadFromString(Linked, &store, comptime linkedScene(&.{ .{ 1, 2 }, .{ 2, null } }));
    const first = store.get(store.handleOf(uuid(1)).?).?;
    try testing.expect(store.uuidOf(first.next.?).?.eql(uuid(2)));
}

const Evolving = struct {
    kept: u8,
    added_with_default: u8 = 5,
};

test "a file from an older or newer version of the type still loads" {
    var prng = std.Random.DefaultPrng.init(1);
    var store = testStore(Evolving, &prng);
    defer store.deinit();

    // `removed` is a field the type no longer has; `added_with_default` is one the file predates.
    try loadFromString(Evolving, &store,
        \\{"format":"egg9.scene","version":1,"entities":[
        \\  {"uuid":"00000000-0000-4000-8000-000000000001","data":{"kept":1,"removed":true}}
        \\]}
    );
    const entity = store.get(store.handleOf(uuid(1)).?).?.*;
    try testing.expectEqual(Evolving{ .kept = 1, .added_with_default = 5 }, entity);
}

test "a missing field with no default fails, and says which field" {
    var prng = std.Random.DefaultPrng.init(1);
    var store = testStore(Evolving, &prng);
    defer store.deinit();

    var diagnostics: scene.Diagnostics = .{};
    var reader: std.Io.Reader = .fixed(
        \\{"format":"egg9.scene","version":1,"entities":[
        \\  {"uuid":"00000000-0000-4000-8000-000000000003","data":{"added_with_default":1}}
        \\]}
    );
    try testing.expectError(error.MissingField, scene.load(Evolving, &store, testing.allocator, &reader, &diagnostics));
    try testing.expectEqualStrings("data.kept", diagnostics.path);
    try testing.expect(diagnostics.entity.?.eql(uuid(3)));
    try testing.expectEqual(@as(u32, 0), store.count());
}

test "a reference to an entity the file does not contain fails, leaving the store empty" {
    var prng = std.Random.DefaultPrng.init(1);
    var store = testStore(Linked, &prng);
    defer store.deinit();

    try testing.expectError(
        error.UnknownEntityUuid,
        loadFromString(Linked, &store, comptime linkedScene(&.{ .{ 1, null }, .{ 2, 9 } })),
    );
    try testing.expectEqual(@as(u32, 0), store.count());
}

test "a uuid that appears twice in a file fails, leaving the store empty" {
    var prng = std.Random.DefaultPrng.init(1);
    var store = testStore(Linked, &prng);
    defer store.deinit();

    try testing.expectError(
        error.DuplicateEntityUuid,
        loadFromString(Linked, &store, comptime linkedScene(&.{ .{ 1, null }, .{ 1, null } })),
    );
    try testing.expectEqual(@as(u32, 0), store.count());
}

test "something that is not a scene file of this version is rejected by name" {
    var prng = std.Random.DefaultPrng.init(1);
    var store = testStore(Linked, &prng);
    defer store.deinit();

    try testing.expectError(error.NotASceneFile, loadFromString(Linked, &store, "{\"format\":\"egg9.registry\",\"version\":1,\"entities\":[]}"));
    try testing.expectError(error.NotASceneFile, loadFromString(Linked, &store, "[]"));
    try testing.expectError(error.UnsupportedSceneVersion, loadFromString(Linked, &store, "{\"format\":\"egg9.scene\",\"version\":2,\"entities\":[]}"));
    try testing.expectEqual(@as(u32, 0), store.count());
}

test "loading into a store that already has entities is refused and leaves them alone" {
    var prng = std.Random.DefaultPrng.init(1);
    var store = testStore(Linked, &prng);
    defer store.deinit();

    const existing = try store.create(.{ .next = null });
    try testing.expectError(error.StoreNotEmpty, loadFromString(Linked, &store, comptime linkedScene(&.{.{ 1, null }})));
    try testing.expectEqual(@as(u32, 1), store.count());
    try testing.expect(store.get(existing) != null);
}

test "saving a reference to a destroyed entity fails, and says where" {
    var prng = std.Random.DefaultPrng.init(1);
    var store = testStore(Linked, &prng);
    defer store.deinit();

    const target = try store.createWithUuid(uuid(1), .{ .next = null });
    _ = try store.createWithUuid(uuid(2), .{ .next = target });
    store.destroy(target);

    var diagnostics: scene.Diagnostics = .{};
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    try testing.expectError(error.DanglingEntityHandle, scene.save(Linked, &store, &out.writer, &diagnostics));
    try testing.expectEqualStrings("data.next", diagnostics.path);
    try testing.expect(diagnostics.entity.?.eql(uuid(2)));
}

const Named = struct {
    name: utils.BoundedString(16),
    tags: utils.BoundedArray(u8, 4),
};

test "bounded strings and arrays are written as a string and as only their live items" {
    var prng = std.Random.DefaultPrng.init(1);
    var store = testStore(Named, &prng);
    defer store.deinit();

    _ = try store.createWithUuid(uuid(1), .{
        .name = try .fromText("crate"),
        .tags = try .fromSlice(&.{ 7, 9 }),
    });
    const written = try saveToString(Named, &store);
    defer testing.allocator.free(written);
    try testing.expectEqualStrings(
        \\{
        \\  "format": "egg9.scene",
        \\  "version": 1,
        \\  "entities": [
        \\    {
        \\      "uuid": "00000000-0000-4000-8000-000000000001",
        \\      "data": {
        \\        "name": "crate",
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
    links: utils.BoundedArray(EntityHandle, 4),
    route: utils.BoundedArray(Waypoint, 3),
};

test "bounded containers round-trip, including text that needs escaping and handles inside a list" {
    var prng = std.Random.DefaultPrng.init(1);
    var store = testStore(Rich, &prng);
    defer store.deinit();

    const a = try store.createWithUuid(uuid(1), .{ .label = .{}, .links = .{}, .route = .{} });
    const b = try store.createWithUuid(uuid(2), .{ .label = .{}, .links = .{}, .route = .{} });
    const label = "Ångström \"quoted\" \\ ok";
    _ = try store.createWithUuid(uuid(3), .{
        .label = try .fromText(label),
        .links = try .fromSlice(&.{ b, a, b }),
        .route = try .fromSlice(&.{ .{ .x = 1, .y = -2 }, .{ .x = 300, .y = 4 } }),
    });

    const written = try saveToString(Rich, &store);
    defer testing.allocator.free(written);
    var loaded = testStore(Rich, &prng);
    defer loaded.deinit();
    try loadFromString(Rich, &loaded, written);

    const entity = loaded.get(loaded.handleOf(uuid(3)).?).?;
    try testing.expectEqualStrings(label, entity.label.text());
    try testing.expect(entity.route.eql(try .fromSlice(&.{ .{ .x = 1, .y = -2 }, .{ .x = 300, .y = 4 } })));

    // Handles are per store, so each link is checked by the uuid it resolves to, in order.
    const links = entity.links.constSlice();
    try testing.expectEqual(@as(usize, 3), links.len);
    for (links, [_]u8{ 2, 1, 2 }) |link, expected| {
        try testing.expect(loaded.uuidOf(link).?.eql(uuid(expected)));
    }
}

test "text or a list longer than the field's capacity fails the load, and says which field" {
    var prng = std.Random.DefaultPrng.init(1);
    var store = testStore(Named, &prng);
    defer store.deinit();

    var diagnostics: scene.Diagnostics = .{};
    var reader: std.Io.Reader = .fixed(
        \\{"format":"egg9.scene","version":1,"entities":[
        \\  {"uuid":"00000000-0000-4000-8000-000000000001","data":{"name":"seventeen bytes!!","tags":[]}}
        \\]}
    );
    try testing.expectError(error.CapacityExceeded, scene.load(Named, &store, testing.allocator, &reader, &diagnostics));
    try testing.expectEqualStrings("data.name", diagnostics.path);
    try testing.expectEqual(@as(u32, 0), store.count());

    diagnostics = .{};
    reader = .fixed(
        \\{"format":"egg9.scene","version":1,"entities":[
        \\  {"uuid":"00000000-0000-4000-8000-000000000001","data":{"name":"ok","tags":[1,2,3,4,5]}}
        \\]}
    );
    try testing.expectError(error.CapacityExceeded, scene.load(Named, &store, testing.allocator, &reader, &diagnostics));
    try testing.expectEqualStrings("data.tags", diagnostics.path);
    try testing.expectEqual(@as(u32, 0), store.count());
}

test "saving text that is not UTF-8 fails, and says which field" {
    var prng = std.Random.DefaultPrng.init(1);
    var store = testStore(Named, &prng);
    defer store.deinit();

    _ = try store.createWithUuid(uuid(1), .{ .name = try .fromText("bad \xff byte"), .tags = .{} });

    var diagnostics: scene.Diagnostics = .{};
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    try testing.expectError(error.InvalidUtf8, scene.save(Named, &store, &out.writer, &diagnostics));
    try testing.expectEqualStrings("data.name", diagnostics.path);
}

/// The sanctioned place for a pointer: runtime-only state, listed as transient so it is never
/// written and comes back as its default.
const Cached = struct {
    value: u32,
    cached: ?*const u32 = null,

    pub const scene_transient = .{.cached};
};

test "a pointer in a transient field is skipped on save and comes back as its default" {
    var prng = std.Random.DefaultPrng.init(1);
    var store = testStore(Cached, &prng);
    defer store.deinit();

    const somewhere: u32 = 5;
    _ = try store.createWithUuid(uuid(1), .{ .value = 1, .cached = &somewhere });

    const written = try saveToString(Cached, &store);
    defer testing.allocator.free(written);
    try testing.expect(std.mem.indexOf(u8, written, "cached") == null);

    var loaded = testStore(Cached, &prng);
    defer loaded.deinit();
    try loadFromString(Cached, &loaded, written);
    const entity = loaded.get(loaded.handleOf(uuid(1)).?).?.*;
    try testing.expectEqual(@as(u32, 1), entity.value);
    try testing.expectEqual(@as(?*const u32, null), entity.cached);
}

//! Scene files end to end: authored entities into a string through `save`, and back through `load`.
//! Plus the pattern a game uses to build its live world from a loaded scene.
//!
//! Their own file rather than beside the code, per the root `CLAUDE.md`'s placement rule: these use
//! nothing private, and each one exercises the container, the walkers and the file format at once.

const std = @import("std");
const math = @import("math");
const asset = @import("asset");
const utils = @import("utils");
const scene = @import("scene.zig");
const entities = @import("../entities/entity_store.zig");

const testing = std.testing;
const EntityUuid = scene.EntityUuid;

/// A readable, valid v4 uuid ending in `n`, so expected files can be written by hand.
fn uuid(n: u8) EntityUuid {
    return EntityUuid.fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

fn saveToString(comptime Entity: type, authored: *const scene.Scene(Entity)) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    errdefer out.deinit();
    try authored.save(&out.writer, null);
    return out.toOwnedSlice();
}

fn loadFromString(comptime Entity: type, bytes: []const u8) !scene.Scene(Entity) {
    var reader: std.Io.Reader = .fixed(bytes);
    return scene.Scene(Entity).load(testing.allocator, &reader, null);
}

/// Small enough to write out by hand, and covering what the format has to decide: a default, and a
/// union with a `void` variant and a variant holding a reference.
const Small = struct {
    hp: u8,
    speed: f32 = 1.5,
    mode: union(enum) {
        idle,
        chase: ?EntityUuid,
    },
};

// Entities are added out of uuid order and come out sorted, the reference is the target's uuid, and
// the `void` variant is `{}`.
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
    var authored = scene.Scene(Small).init(testing.allocator);
    defer authored.deinit();

    try authored.put(uuid(2), .{ .hp = 10, .mode = .idle });
    try authored.put(uuid(1), .{ .hp = 3, .speed = 0.1, .mode = .{ .chase = uuid(2) } });

    const written = try saveToString(Small, &authored);
    defer testing.allocator.free(written);
    try testing.expectEqualStrings(small_scene, written);
}

test "loading then saving a scene reproduces it byte for byte" {
    var authored = try loadFromString(Small, small_scene);
    defer authored.deinit();

    const again = try saveToString(Small, &authored);
    defer testing.allocator.free(again);
    try testing.expectEqualStrings(small_scene, again);
}

test "create mints a uuid, put refuses a duplicate, and remove takes an entity out" {
    var prng = std.Random.DefaultPrng.init(1);
    var authored = scene.Scene(Small).init(testing.allocator);
    defer authored.deinit();

    const made = try authored.create(prng.random(), .{ .hp = 1, .mode = .idle });
    try testing.expectEqual(@as(u8, 1), authored.get(made).?.hp);
    try testing.expectError(error.DuplicateEntityUuid, authored.put(made, .{ .hp = 2, .mode = .idle }));
    try testing.expectEqual(@as(u8, 1), authored.get(made).?.hp);

    try testing.expect(authored.remove(made));
    try testing.expectEqual(null, authored.get(made));
    try testing.expect(!authored.remove(made));
}

const Team = enum { red, blue };

/// A fat authored entity with one of every kind of leaf the format supports.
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

test "every supported field kind survives a round trip" {
    var authored = scene.Scene(Fat).init(testing.allocator);
    defer authored.deinit();

    const original = Fat{
        .id_number = 42,
        .big = std.math.maxInt(u64),
        .offset = -300,
        .health = 0.1,
        .precise = 0.1,
        .alive = true,
        .team = .blue,
        .transform = .{ .translation = .{ .x = 1.25, .y = -2, .z = 0.5 }, .scale = .{ .x = 3, .y = 4 }, .rotation = 0.3 },
        .texture = try asset.TextureHandle.parse("11111111-2222-4333-8444-555555555555"),
        .no_texture = null,
        .target = uuid(7),
        .waypoints = .{ .{ .x = 1, .y = 2 }, .{ .x = 3, .y = 4 }, .{ .x = 5, .y = 6 } },
        .nested = .{ .a = 9, .b = .{ .c = true } },
    };
    try authored.put(uuid(8), original);

    const written = try saveToString(Fat, &authored);
    defer testing.allocator.free(written);
    var loaded = try loadFromString(Fat, written);
    defer loaded.deinit();

    try testing.expectEqualDeep(original, loaded.get(uuid(8)).?.*);
}

const Hybrid = struct {
    position: math.Vec2f,
    kind: union(enum) {
        player: struct { lives: u8 },
        door: struct { locked: bool, opens: ?EntityUuid },
        marker,
    },
};

test "a struct with a kind union round-trips every variant" {
    var authored = scene.Scene(Hybrid).init(testing.allocator);
    defer authored.deinit();

    try authored.put(uuid(1), .{ .position = .{ .x = 0, .y = 0 }, .kind = .marker });
    try authored.put(uuid(2), .{ .position = .{ .x = 1, .y = 1 }, .kind = .{ .player = .{ .lives = 3 } } });
    try authored.put(uuid(3), .{ .position = .{ .x = 2, .y = 2 }, .kind = .{ .door = .{ .locked = true, .opens = uuid(1) } } });

    const written = try saveToString(Hybrid, &authored);
    defer testing.allocator.free(written);
    var loaded = try loadFromString(Hybrid, written);
    defer loaded.deinit();

    try testing.expectEqual(@as(usize, 3), loaded.count());
    for (authored.uuids(), authored.entities()) |id, entity| {
        try testing.expectEqualDeep(entity, loaded.get(id).?.*);
    }
}

/// An authored entity that is nothing but a union: identity lives in the scene's keys, so no id field
/// has to be repeated in every variant.
const Bare = union(enum) {
    rock: struct { mass: f32 },
    spawner: struct { spawns: ?EntityUuid },
};

test "a bare union entity round-trips" {
    var authored = scene.Scene(Bare).init(testing.allocator);
    defer authored.deinit();

    try authored.put(uuid(1), .{ .rock = .{ .mass = 2.5 } });
    try authored.put(uuid(2), .{ .spawner = .{ .spawns = uuid(1) } });

    const written = try saveToString(Bare, &authored);
    defer testing.allocator.free(written);
    var loaded = try loadFromString(Bare, written);
    defer loaded.deinit();

    try testing.expectEqual(@as(f32, 2.5), loaded.get(uuid(1)).?.rock.mass);
    try testing.expect(loaded.get(uuid(2)).?.spawner.spawns.?.eql(uuid(1)));
}

const Evolving = struct {
    kept: u8,
    added_with_default: u8 = 5,
};

test "a file from an older or newer version of the type still loads" {
    // `removed` is a field the type no longer has; `added_with_default` is one the file predates.
    var authored = try loadFromString(Evolving,
        \\{"format":"egg9.scene","version":1,"entities":[
        \\  {"uuid":"00000000-0000-4000-8000-000000000001","data":{"kept":1,"removed":true}}
        \\]}
    );
    defer authored.deinit();
    try testing.expectEqual(Evolving{ .kept = 1, .added_with_default = 5 }, authored.get(uuid(1)).?.*);
}

test "a missing field with no default fails, and says which field" {
    var diagnostics: scene.Diagnostics = .{};
    var reader: std.Io.Reader = .fixed(
        \\{"format":"egg9.scene","version":1,"entities":[
        \\  {"uuid":"00000000-0000-4000-8000-000000000001","data":{"kept":1}},
        \\  {"uuid":"00000000-0000-4000-8000-000000000003","data":{"added_with_default":1}}
        \\]}
    );
    // The first entity is already in the scene being built when the second fails; the testing
    // allocator's leak check is what proves a failed load frees it.
    try testing.expectError(error.MissingField, scene.Scene(Evolving).load(testing.allocator, &reader, &diagnostics));
    try testing.expectEqualStrings("data.kept", diagnostics.path);
    try testing.expect(diagnostics.entity.?.eql(uuid(3)));

    // What `Scene.loadAsset` logs, so a failure in a real file reads as a location rather than a bare
    // error name.
    var line: [128]u8 = undefined;
    try testing.expectEqualStrings(
        "at 'data.kept' in entity 00000000-0000-4000-8000-000000000003",
        try std.fmt.bufPrint(&line, "{f}", .{diagnostics}),
    );
}

test "diagnostics print only what they know" {
    var line: [128]u8 = undefined;
    try testing.expectEqualStrings("", try std.fmt.bufPrint(&line, "{f}", .{scene.Diagnostics{}}));
    try testing.expectEqualStrings("at 'data.x'", try std.fmt.bufPrint(&line, "{f}", .{scene.Diagnostics{ .path = "data.x" }}));
}

test "a uuid that appears twice in a file fails" {
    try testing.expectError(error.DuplicateEntityUuid, loadFromString(Evolving,
        \\{"format":"egg9.scene","version":1,"entities":[
        \\  {"uuid":"00000000-0000-4000-8000-000000000001","data":{"kept":1}},
        \\  {"uuid":"00000000-0000-4000-8000-000000000001","data":{"kept":2}}
        \\]}
    ));
}

test "something that is not a scene file of this version is rejected by name" {
    try testing.expectError(error.NotASceneFile, loadFromString(Evolving, "{\"format\":\"egg9.registry\",\"version\":1,\"entities\":[]}"));
    try testing.expectError(error.NotASceneFile, loadFromString(Evolving, "[]"));
    try testing.expectError(error.UnsupportedSceneVersion, loadFromString(Evolving, "{\"format\":\"egg9.scene\",\"version\":2,\"entities\":[]}"));
}

const Named = struct {
    name: utils.BoundedString(16),
    tags: utils.BoundedArray(u8, 4),
};

test "bounded strings and arrays are written as a string and as only their live items" {
    var authored = scene.Scene(Named).init(testing.allocator);
    defer authored.deinit();

    try authored.put(uuid(1), .{
        .name = try .fromText("crate"),
        .tags = try .fromSlice(&.{ 7, 9 }),
    });
    const written = try saveToString(Named, &authored);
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
    links: utils.BoundedArray(EntityUuid, 4),
    route: utils.BoundedArray(Waypoint, 3),
};

test "bounded containers round-trip, including text that needs escaping and references in a list" {
    var authored = scene.Scene(Rich).init(testing.allocator);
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

    const entity = loaded.get(uuid(3)).?;
    try testing.expectEqualStrings(label, entity.label.text());
    try testing.expect(entity.links.eql(authored.get(uuid(3)).?.links));
    try testing.expect(entity.route.eql(authored.get(uuid(3)).?.route));
}

test "text or a list longer than the field's capacity fails the load, and says which field" {
    var diagnostics: scene.Diagnostics = .{};
    var reader: std.Io.Reader = .fixed(
        \\{"format":"egg9.scene","version":1,"entities":[
        \\  {"uuid":"00000000-0000-4000-8000-000000000001","data":{"name":"seventeen bytes!!","tags":[]}}
        \\]}
    );
    try testing.expectError(error.CapacityExceeded, scene.Scene(Named).load(testing.allocator, &reader, &diagnostics));
    try testing.expectEqualStrings("data.name", diagnostics.path);

    diagnostics = .{};
    reader = .fixed(
        \\{"format":"egg9.scene","version":1,"entities":[
        \\  {"uuid":"00000000-0000-4000-8000-000000000001","data":{"name":"ok","tags":[1,2,3,4,5]}}
        \\]}
    );
    try testing.expectError(error.CapacityExceeded, scene.Scene(Named).load(testing.allocator, &reader, &diagnostics));
    try testing.expectEqualStrings("data.tags", diagnostics.path);
}

test "saving text that is not UTF-8 fails, and says which field" {
    var authored = scene.Scene(Named).init(testing.allocator);
    defer authored.deinit();
    try authored.put(uuid(1), .{ .name = try .fromText("bad \xff byte"), .tags = .{} });

    var diagnostics: scene.Diagnostics = .{};
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    try testing.expectError(error.InvalidUtf8, authored.save(&out.writer, &diagnostics));
    try testing.expectEqualStrings("data.name", diagnostics.path);
}

// ---------------------------------------------------------------------------------------------------
// The pattern a game uses to turn a loaded scene into its live world. Game code, not engine code: the
// engine never sees `Live`, and nothing here is a library call the engine provides.

/// What the level file holds. `target` points at an entity that comes *later* in the file.
const Guard = struct {
    hp: u8,
    target: ?EntityUuid,
};

/// What the game plays with: a handle instead of a uuid, and a pointer the scene file could never
/// hold.
const Live = struct {
    hp: u8,
    target: ?entities.EntityHandle,
    scratch: *const u32,
};

test "a live world is built from a loaded scene" {
    var authored = try loadFromString(Guard,
        \\{"format":"egg9.scene","version":1,"entities":[
        \\  {"uuid":"00000000-0000-4000-8000-000000000001","data":{"hp":10,"target":"00000000-0000-4000-8000-000000000002"}},
        \\  {"uuid":"00000000-0000-4000-8000-000000000002","data":{"hp":20,"target":null}}
        \\]}
    );
    defer authored.deinit();

    var world = entities.EntityStore(Live).init(testing.allocator);
    defer world.deinit();
    var handles: std.AutoHashMapUnmanaged(EntityUuid, entities.EntityHandle) = .empty;
    defer handles.deinit(testing.allocator);
    const shared_scratch: u32 = 0;

    // 1. A live slot for every entity before building any, so a reference can name an entity that
    //    comes later in the file.
    for (authored.uuids()) |id| {
        try handles.put(testing.allocator, id, try world.create(undefined));
    }
    // 2. Build each live entity, resolving uuid references to handles. An unknown uuid is the game's
    //    to decide about; here it is an error.
    for (authored.uuids(), authored.entities()) |id, guard| {
        world.get(handles.get(id).?).?.* = .{
            .hp = guard.hp,
            .target = if (guard.target) |target| handles.get(target) orelse return error.UnknownEntity else null,
            .scratch = &shared_scratch,
        };
    }

    const first = world.get(handles.get(uuid(1)).?).?;
    const second_handle = handles.get(uuid(2)).?;
    try testing.expect(first.target.?.eql(second_handle));
    try testing.expectEqual(@as(u8, 20), world.get(first.target.?).?.hp);
    try testing.expectEqual(null, world.get(second_handle).?.target);
}

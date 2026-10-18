//! Scenes, as a game uses them: entities holding the engine's components and nothing else
//! (`Components`), each named entity's name its tag. A game loads a `Scene`, queries it and builds its
//! live world from it; an editor edits it.
//!
//! **What a scene holds is this; how it is stored and saved is `engine.entities`** —
//! `entities.Store(Components)`, generic so its rules are tested on component sets of their own, and
//! below the systems. This is the one set the engine fixes on top of it. It was `engine.scene`, a
//! name that did not say what it was; the storage was `engine.scene`, which this took.

const std = @import("std");
const core = @import("core");
const asset = @import("asset");
const entities = @import("../entities/entities.zig");

const log = std.log.scoped(.scene);

pub const Components = @import("Components.zig");
/// A scene of the engine's components: what a scene asset holds.
pub const Scene = entities.Store(Components);
/// One whole entity, every component optional.
pub const Entity = Scene.Entity;

comptime {
    // The build reads entities' names from scene files under `asset.scene.name_component`, without
    // the engine; this is the component it must be.
    const key = asset.scene.name_component;
    if (!@hasField(Components, key) or @FieldType(Components, key) != entities.Name) {
        @compileError("the build reads an entity's name under \"" ++ key ++ "\" (`asset.scene.name_component`), so that must be the `entities.Name` component");
    }
}

/// What is wrong with a scene's names, by entity.
pub const NameProblem = union(enum) {
    /// An entity whose name is empty: there is no constant to make of it.
    empty: asset.EntityUuid,
    /// Two entities sharing a name, in uuid order.
    duplicate: [2]asset.EntityUuid,
};

/// The first thing wrong with `authored`'s names — `asset.scene.nameProblem`'s rule, applied to a
/// scene in memory — or `null` when every name is one entity's and none is empty. What a tool checks
/// before writing a scene the build would refuse.
pub fn nameProblem(allocator: std.mem.Allocator, authored: *const Scene) !?NameProblem {
    var names: std.ArrayList([]const u8) = .empty;
    defer names.deinit(allocator);
    var uuids: std.ArrayList(asset.EntityUuid) = .empty;
    defer uuids.deinit(allocator);
    var named = authored.constQuery(&.{.name});
    while (named.next()) |entity| {
        try names.append(allocator, entity.name.text());
        try uuids.append(allocator, entity.uuid);
    }
    return switch (asset.scene.nameProblem(names.items) orelse return null) {
        .empty => |index| .{ .empty = uuids.items[index] },
        .duplicate => |pair| .{ .duplicate = .{ uuids.items[pair.first], uuids.items[pair.second] } },
    };
}

/// Load the scene `handle` and make each prefab instance in it whole (`resolve`), loading each prefab
/// it names once. What a game builds its live world from: entities as complete as if every component
/// were written on each, still naming their prefab (`instancesOf`). Nothing is spawned — the scene is
/// authored data, and what each entity becomes is the game's.
///
/// A failure is logged with what it is about — the field and entity for a scene, the prefab and the
/// entity naming it for a prefab — since a bare `error.MissingField` is useless in a real file. Every
/// file is unloaded on every path: the scene keeps nothing pointing into them.
pub fn loadAsset(allocator: std.mem.Allocator, assets: core.Assets, handle: asset.SceneHandle) !Scene {
    try assets.loadScene(handle);
    defer assets.unload(.{ .scene = handle });
    const bytes = assets.sceneBytes(handle) orelse return error.AssetNotLoaded;

    var diagnostics: entities.Diagnostics = .{};
    var loaded = Scene.parse(allocator, bytes, &diagnostics) catch |err| {
        log.err("scene {f}: {t} {f}", .{ handle, err, diagnostics });
        return err;
    };
    errdefer loaded.deinit();
    try resolveInstances(allocator, assets, &loaded);
    return loaded;
}

/// A prefab file's one entity: a scene file holding exactly one, which names no prefab itself —
/// nesting is not built, and is refused rather than half-resolved.
pub fn parsePrefab(allocator: std.mem.Allocator, bytes: []const u8, diagnostics: ?*entities.Diagnostics) !Entity {
    var file = try Scene.parse(allocator, bytes, diagnostics);
    defer file.deinit();
    if (file.count() != 1) return error.PrefabNotOneEntity;
    const prefab = file.entity(file.uuids()[0]).?;
    if (prefab.prefab != null) return error.NestedPrefab;
    return prefab;
}

/// An instance of `prefab` made whole: each component is the instance's own when it has one — an
/// override, whole — and the prefab's otherwise. The one statement of the rule, which loading a scene
/// and an editor drawing one both apply.
///
/// **It completes authored data and spawns nothing**: the result is an `Entity`, what a scene file
/// could have held written out. It is not `instantiate`, which reads as the engine making live
/// entities; that stays the game's.
///
/// `name` and `prefab` are never the prefab's: a name is one entity's tag, and an instance names its
/// prefab itself.
pub fn resolve(prefab: Entity, instance: Entity) Entity {
    var whole = instance;
    inline for (@typeInfo(Entity).@"struct".field_names) |name| {
        if (comptime std.mem.eql(u8, name, "name") or std.mem.eql(u8, name, "prefab")) continue;
        if (@field(whole, name) == null) @field(whole, name) = @field(prefab, name);
    }
    return whole;
}

/// Every entity of `scene` naming a prefab, made whole from it — each prefab loaded, parsed and
/// unloaded once.
fn resolveInstances(allocator: std.mem.Allocator, assets: core.Assets, of: *Scene) !void {
    var prefabs: std.AutoArrayHashMapUnmanaged(asset.PrefabHandle, Entity) = .empty;
    defer prefabs.deinit(allocator);
    // The uuids first: replacing an entity changes the maps a query walks.
    var instances: std.ArrayList(asset.EntityUuid) = .empty;
    defer instances.deinit(allocator);
    var named = of.constQuery(&.{.prefab});
    while (named.next()) |instance| try instances.append(allocator, instance.uuid);

    for (instances.items) |uuid| {
        const instance = of.entity(uuid).?;
        const handle = instance.prefab.?;
        const slot = try prefabs.getOrPut(allocator, handle);
        if (!slot.found_existing) {
            errdefer _ = prefabs.swapRemove(handle);
            slot.value_ptr.* = loadPrefab(allocator, assets, handle) catch |err| {
                log.err("prefab {f}, named by entity {f}: {t}", .{ handle, uuid, err });
                return err;
            };
        }
        try of.replace(uuid, resolve(slot.value_ptr.*, instance));
    }
}

/// The prefab `handle`'s one entity, loaded, parsed and unloaded — what `loadAsset` resolves with, and
/// what an editor drawing instances caches. A failure is logged with the prefab and where in it.
pub fn loadPrefab(allocator: std.mem.Allocator, assets: core.Assets, handle: asset.PrefabHandle) !Entity {
    try assets.loadPrefab(handle);
    defer assets.unload(.{ .prefab = handle });
    const bytes = assets.prefabBytes(handle) orelse return error.AssetNotLoaded;
    var diagnostics: entities.Diagnostics = .{};
    return parsePrefab(allocator, bytes, &diagnostics) catch |err| {
        log.err("prefab {f}: {t} {f}", .{ handle, err, diagnostics });
        return err;
    };
}

/// The instances of `prefab` in `of`, by uuid: how a game finds every coin without naming each.
pub fn instancesOf(of: *const Scene, prefab: asset.PrefabHandle) Instances {
    return .{ .walk = of.constQuery(&.{.prefab}), .prefab = prefab };
}

pub const Instances = struct {
    walk: Scene.ConstQuery(&.{.prefab}),
    prefab: asset.PrefabHandle,

    pub fn next(self: *Instances) ?asset.EntityUuid {
        while (self.walk.next()) |entity| {
            if (entity.prefab.eql(self.prefab)) return entity.uuid;
        }
        return null;
    }
};

fn testUuid(n: u8) asset.EntityUuid {
    return .fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

test "a name two entities share is found, naming both, and so is an empty one" {
    var authored: Scene = .init(std.testing.allocator);
    defer authored.deinit();
    try authored.put(testUuid(1), .{ .name = try .fromText("coin") });
    try authored.put(testUuid(2), .{ .name = try .fromText("saw") });
    try authored.put(testUuid(3), .{});
    try std.testing.expectEqual(@as(?NameProblem, null), try nameProblem(std.testing.allocator, &authored));

    try authored.put(testUuid(4), .{ .name = try .fromText("coin") });
    const duplicate = (try nameProblem(std.testing.allocator, &authored)) orelse return error.TestExpectedProblem;
    try std.testing.expect(duplicate.duplicate[0].eql(testUuid(1)));
    try std.testing.expect(duplicate.duplicate[1].eql(testUuid(4)));

    authored.get(testUuid(4), .name).?.* = try .fromText("");
    const empty = (try nameProblem(std.testing.allocator, &authored)) orelse return error.TestExpectedProblem;
    try std.testing.expect(empty.empty.eql(testUuid(4)));
}

fn testPrefab(n: u8) asset.PrefabHandle {
    return .fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

test "an instance takes what it lacks from its prefab, keeps its own, and never its prefab's name" {
    const prefab: Entity = .{
        .name = try .fromText("coin"),
        .transform = .{ .position = .{ .x = 9, .y = 9, .z = 9 } },
        .tilemap = .{ .map = .fromInt(0x00000000_0000_4000_8000_0000000000a1) },
        .tilemap_collider = .{ .map = .fromInt(0x00000000_0000_4000_8000_0000000000a1) },
    };
    const instance: Entity = .{
        .prefab = testPrefab(1),
        .transform = .{ .position = .{ .x = 1, .y = 2, .z = 0.5 } },
        .tilemap = .{ .map = .fromInt(0x00000000_0000_4000_8000_0000000000b2) },
    };
    const whole = resolve(prefab, instance);
    // Its own: the place and the overridden map.
    try std.testing.expectEqual(@as(f32, 1), whole.transform.?.position.x);
    try std.testing.expect(whole.tilemap.?.map.eql(instance.tilemap.?.map));
    // The prefab's: what it lacked.
    try std.testing.expect(whole.tilemap_collider.?.map.eql(prefab.tilemap_collider.?.map));
    // Never the prefab's: a tag, and which prefab.
    try std.testing.expect(whole.name == null);
    try std.testing.expect(whole.prefab.?.eql(testPrefab(1)));
}

test "a prefab file holds exactly one entity, which names no prefab" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const one =
        \\{"format":"egg9.scene","version":2,"entities":[
        \\  {"uuid":"00000000-0000-4000-8000-000000000001","components":{"name":"coin"}}
        \\]}
    ;
    try std.testing.expectEqualStrings("coin", (try parsePrefab(std.testing.allocator, one, null)).name.?.text());
    const two =
        \\{"format":"egg9.scene","version":2,"entities":[
        \\  {"uuid":"00000000-0000-4000-8000-000000000001","components":{}},
        \\  {"uuid":"00000000-0000-4000-8000-000000000002","components":{}}
        \\]}
    ;
    try std.testing.expectError(error.PrefabNotOneEntity, parsePrefab(std.testing.allocator, two, null));
    const nested =
        \\{"format":"egg9.scene","version":2,"entities":[
        \\  {"uuid":"00000000-0000-4000-8000-000000000001","components":{"prefab":"00000000-0000-4000-8000-000000000003"}}
        \\]}
    ;
    try std.testing.expectError(error.NestedPrefab, parsePrefab(std.testing.allocator, nested, null));
}

test "the instances of one prefab are found, and only those" {
    var authored: Scene = .init(std.testing.allocator);
    defer authored.deinit();
    try authored.put(testUuid(1), .{ .prefab = testPrefab(1) });
    try authored.put(testUuid(2), .{ .prefab = testPrefab(2) });
    try authored.put(testUuid(3), .{});
    try authored.put(testUuid(4), .{ .prefab = testPrefab(1) });
    var coins = instancesOf(&authored, testPrefab(1));
    try std.testing.expect(coins.next().?.eql(testUuid(1)));
    try std.testing.expect(coins.next().?.eql(testUuid(4)));
    try std.testing.expectEqual(@as(?asset.EntityUuid, null), coins.next());
}

//! Scenes, as an app uses them: entities holding the engine's components and nothing else
//! (`Components`), a tagged entity findable by its tag. An app loads a `Scene`, queries it and builds
//! its live world from it; an editor edits it.
//!
//! **What a scene holds is this; how it is stored and saved is `engine.entities`** —
//! `entities.Store(Components)`, generic so its rules are tested on component sets of their own, and
//! below the systems. This is the one set the engine fixes on top of it.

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

pub const Prefabs = @import("Prefabs.zig");
pub const measureDrawnBounds = @import("bounds.zig").measureDrawnBounds;

comptime {
    // The build reads entities' tags from scene files under `asset.scene.tag_component`, without
    // the engine; this is the component it must be.
    const key = asset.scene.tag_component;
    if (!@hasField(Components, key) or @FieldType(Components, key) != entities.Tag) {
        @compileError("the build reads an entity's tag under \"" ++ key ++ "\" (`asset.scene.tag_component`), so that must be the `entities.Tag` component");
    }
}

/// A tag more than one entity of a scene has: the tag, and every entity using it, in uuid order.
pub const TagConflict = struct {
    tag: []const u8,
    entities: []const asset.EntityUuid,
};

/// Every tag more than one entity of `authored` has — `asset.scene.findTagConflicts`'s rule, applied to
/// a scene in memory: what a tool checks before writing a scene the build would refuse. Everything
/// returned is in `arena`; a conflict's `tag` points into the scene, valid while it is unchanged.
pub fn findTagConflicts(arena: std.mem.Allocator, authored: *const Scene) ![]const TagConflict {
    var tags: std.ArrayList([]const u8) = .empty;
    var uuids: std.ArrayList(asset.EntityUuid) = .empty;
    var tagged = authored.constQuery(&.{.tag});
    while (tagged.next()) |entity| {
        try tags.append(arena, entity.tag.text());
        try uuids.append(arena, entity.uuid);
    }
    const found = try asset.scene.findTagConflicts(arena, tags.items);
    const conflicts = try arena.alloc(TagConflict, found.len);
    for (found, conflicts) |by_index, *conflict| {
        const users = try arena.alloc(asset.EntityUuid, by_index.entities.len);
        for (by_index.entities, users) |index, *user| user.* = uuids.items[index];
        conflict.* = .{ .tag = by_index.tag, .entities = users };
    }
    return conflicts;
}

/// The entity of `authored` tagged `tag`, other than `except`: whose the tag already is, for a tool
/// about to give it to `except` — `null` when it is free. The first in uuid order, if the scene already
/// holds a conflict.
pub fn findTagOwner(authored: *const Scene, tag: []const u8, except: ?asset.EntityUuid) ?asset.EntityUuid {
    var tagged = authored.constQuery(&.{.tag});
    while (tagged.next()) |entity| {
        if (except) |own| if (entity.uuid.eql(own)) continue;
        if (std.mem.eql(u8, entity.tag.text(), tag)) return entity.uuid;
    }
    return null;
}

/// Load the scene `handle` and make each prefab instance in it whole (`resolveInstances`), loading
/// each prefab it names once. What a game builds its live world from: entities as complete as if every
/// component were written on each, still naming their prefab (`instancesOf`). Nothing is spawned — the
/// scene is authored data, and what each entity becomes is the game's.
///
/// A failure is logged with what it is about — the field and entity for a scene, the prefab and where
/// in it for a prefab (`Prefabs`) — since a bare `error.MissingField` is useless in a real file. Every
/// file is unloaded on every path: the scene keeps nothing pointing into them.
pub fn loadAsset(allocator: std.mem.Allocator, assets: core.Assets, handle: asset.SceneHandle) !Scene {
    try assets.loadScene(handle);
    defer assets.unload(.{ .scene = handle });
    const bytes = assets.sceneBytes(handle) orelse return error.AssetNotLoaded;

    var diagnostics: entities.Diagnostics = .{};
    var authored = Scene.parse(allocator, bytes, &diagnostics) catch |err| {
        log.err("scene {f}: {t} {f}", .{ handle, err, diagnostics });
        return err;
    };
    defer authored.deinit();
    var prefabs: Prefabs = .init(allocator, assets);
    defer prefabs.deinit();
    var whole: Scene = .init(allocator);
    errdefer whole.deinit();
    try resolveInstances(&whole, &authored, &prefabs, .fail);
    return whole;
}

/// A prefab file's one entity: a scene file holding exactly one, which names no prefab itself —
/// nesting is not built, and is refused rather than half-resolved. What `Prefabs` keeps.
pub fn parsePrefab(allocator: std.mem.Allocator, bytes: []const u8, diagnostics: ?*entities.Diagnostics) !Entity {
    var file = try Scene.parse(allocator, bytes, diagnostics);
    defer file.deinit();
    if (file.count() != 1) return error.PrefabNotOneEntity;
    const prefab = file.entity(file.uuids()[0]).?;
    if (prefab.prefab != null) return error.NestedPrefab;
    return prefab;
}

/// An instance of `prefab` made whole: each component is the instance's own when it has one — an
/// override, whole — and the prefab's otherwise. The one statement of the rule, which
/// `resolveInstances` applies.
///
/// **It completes authored data and spawns nothing**: the result is an `Entity`, what a scene file
/// could have held written out. It is not `instantiate`, which reads as the engine making live
/// entities; that stays the game's.
///
/// `tag` and `prefab` are never the prefab's: a tag is one entity's, and an instance names its prefab
/// itself.
pub fn resolve(prefab: Entity, instance: Entity) Entity {
    var whole = instance;
    inline for (@typeInfo(Entity).@"struct".field_names) |name| {
        if (comptime std.mem.eql(u8, name, "tag") or std.mem.eql(u8, name, "prefab")) continue;
        if (@field(whole, name) == null) @field(whole, name) = @field(prefab, name);
    }
    return whole;
}

/// What `resolveInstances` does with an instance whose prefab cannot be had.
pub const MissingPrefab = enum {
    /// Fail with the prefab's error: a scene loaded to be played is whole or not at all.
    fail,
    /// Keep the instance as its own components: a scene being edited is drawn whatever else is wrong.
    keep_own,
};

/// Every entity of `from`, each instance made whole from its prefab (`resolve`), into `into`, which is
/// emptied first and keeps its memory. The prefabs come through `prefabs`, so each is loaded once
/// however many instances name it, and however often this runs.
pub fn resolveInstances(into: *Scene, from: *const Scene, prefabs: *Prefabs, missing: MissingPrefab) !void {
    into.clearRetainingCapacity();
    for (from.uuids()) |uuid| {
        var entity = from.entity(uuid).?;
        if (entity.prefab) |handle| {
            if (prefabs.get(handle)) |prefab| {
                entity = resolve(prefab, entity);
            } else |err| switch (missing) {
                .fail => return err,
                .keep_own => if (err == error.OutOfMemory) return err,
            }
        }
        try into.put(uuid, entity);
    }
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

test "every tag two entities share is found with every entity using it, and a tag's owner is found" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var authored: Scene = .init(std.testing.allocator);
    defer authored.deinit();
    try authored.put(testUuid(1), .{ .tag = try .fromText("coin") });
    try authored.put(testUuid(2), .{ .tag = try .fromText("saw") });
    try authored.put(testUuid(3), .{});
    try std.testing.expectEqual(@as(usize, 0), (try findTagConflicts(arena.allocator(), &authored)).len);
    try std.testing.expect(findTagOwner(&authored, "saw", null).?.eql(testUuid(2)));
    // An entity's own tag is not taken from it.
    try std.testing.expectEqual(@as(?asset.EntityUuid, null), findTagOwner(&authored, "saw", testUuid(2)));
    try std.testing.expectEqual(@as(?asset.EntityUuid, null), findTagOwner(&authored, "crate", null));

    try authored.put(testUuid(4), .{ .tag = try .fromText("coin") });
    try authored.put(testUuid(5), .{ .tag = try .fromText("saw") });
    try authored.put(testUuid(6), .{ .tag = try .fromText("coin") });
    const conflicts = try findTagConflicts(arena.allocator(), &authored);
    try std.testing.expectEqual(@as(usize, 2), conflicts.len);
    try std.testing.expectEqualStrings("coin", conflicts[0].tag);
    try std.testing.expectEqual(@as(usize, 3), conflicts[0].entities.len);
    for (conflicts[0].entities, [_]u8{ 1, 4, 6 }) |uuid, n| try std.testing.expect(uuid.eql(testUuid(n)));
    try std.testing.expectEqualStrings("saw", conflicts[1].tag);
    try std.testing.expect(conflicts[1].entities[1].eql(testUuid(5)));
    // With a conflict, the owner of a shared tag is another entity whichever one asks.
    try std.testing.expect(findTagOwner(&authored, "coin", testUuid(1)).?.eql(testUuid(4)));
}

fn testPrefab(n: u8) asset.PrefabHandle {
    return .fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

test "an instance takes what it lacks from its prefab, keeps its own, and never its prefab's tag" {
    const prefab: Entity = .{
        .tag = try .fromText("coin"),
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
    try std.testing.expect(whole.tag == null);
    try std.testing.expect(whole.prefab.?.eql(testPrefab(1)));
}

test "a prefab file holds exactly one entity, which names no prefab" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const one =
        \\{"format":"egg9.scene","version":2,"entities":[
        \\  {"uuid":"00000000-0000-4000-8000-000000000001","components":{"tag":"coin"}}
        \\]}
    ;
    try std.testing.expectEqualStrings("coin", (try parsePrefab(std.testing.allocator, one, null)).tag.?.text());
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

/// An `Assets` serving one prefab file, `coin`, and counting every load asked of it; every other
/// prefab fails to load. Nothing else is asked of it.
const TestPrefabAssets = struct {
    const coin = testPrefab(1);
    const coin_file =
        \\{"format":"egg9.scene","version":2,"entities":[
        \\  {"uuid":"00000000-0000-4000-8000-0000000000c1","components":{"transform":{"position":{"x":9,"y":9,"z":9}},"tilemap":{"map":"00000000-0000-4000-8000-0000000000a1"}}}
        \\]}
    ;
    loads: u32 = 0,
    loaded: u32 = 0,

    fn assets(self: *TestPrefabAssets) core.Assets {
        return .{ .ctx = self, .vtab = &vtab };
    }

    const vtab: core.Assets.VTab = blk: {
        var table: core.Assets.VTab = undefined;
        table.loadPrefab = &loadPrefab;
        table.prefabBytes = &prefabBytes;
        table.unload = &unload;
        break :blk table;
    };

    fn from(ctx: *anyopaque) *TestPrefabAssets {
        return @ptrCast(@alignCast(ctx));
    }
    fn loadPrefab(ctx: *anyopaque, handle: asset.PrefabHandle) anyerror!void {
        from(ctx).loads += 1;
        if (!handle.eql(coin)) return error.AssetNotFound;
        from(ctx).loaded += 1;
    }
    fn prefabBytes(ctx: *anyopaque, handle: asset.PrefabHandle) ?[]const u8 {
        return if (handle.eql(coin) and from(ctx).loaded > 0) coin_file else null;
    }
    fn unload(ctx: *anyopaque, handle: asset.Handle) void {
        if (handle == .prefab and handle.prefab.eql(coin)) from(ctx).loaded -= 1;
    }
};

test "each prefab is loaded once however many instances name it, and unloaded after" {
    var served: TestPrefabAssets = .{};
    var prefabs: Prefabs = .init(std.testing.allocator, served.assets());
    defer prefabs.deinit();
    var authored: Scene = .init(std.testing.allocator);
    defer authored.deinit();
    try authored.put(testUuid(1), .{ .prefab = TestPrefabAssets.coin });
    try authored.put(testUuid(2), .{ .prefab = TestPrefabAssets.coin, .transform = .{ .position = .{ .x = 1, .y = 2, .z = 0 } } });
    try authored.put(testUuid(3), .{});
    var whole: Scene = .init(std.testing.allocator);
    defer whole.deinit();

    try resolveInstances(&whole, &authored, &prefabs, .fail);
    try resolveInstances(&whole, &authored, &prefabs, .fail);
    try std.testing.expectEqual(@as(u32, 1), served.loads);
    try std.testing.expectEqual(@as(u32, 0), served.loaded);
    try std.testing.expectEqual(@as(usize, 3), whole.count());
    try std.testing.expectEqual(@as(f32, 9), whole.entity(testUuid(1)).?.transform.?.position.x);
    try std.testing.expectEqual(@as(f32, 1), whole.entity(testUuid(2)).?.transform.?.position.x);
    try std.testing.expect(whole.entity(testUuid(2)).?.tilemap != null);
    try std.testing.expect(whole.entity(testUuid(3)).?.tilemap == null);
}

test "a prefab that cannot be had fails the resolution, or leaves the instance its own" {
    var served: TestPrefabAssets = .{};
    var prefabs: Prefabs = .init(std.testing.allocator, served.assets());
    defer prefabs.deinit();
    var authored: Scene = .init(std.testing.allocator);
    defer authored.deinit();
    try authored.put(testUuid(1), .{ .prefab = testPrefab(2), .transform = .{ .position = .{ .x = 1, .y = 2, .z = 0 } } });
    try authored.put(testUuid(2), .{ .prefab = TestPrefabAssets.coin });
    var whole: Scene = .init(std.testing.allocator);
    defer whole.deinit();

    try std.testing.expectError(error.AssetNotFound, resolveInstances(&whole, &authored, &prefabs, .fail));
    // Asked again, the same error, and the file is not asked for again.
    try std.testing.expectError(error.AssetNotFound, prefabs.get(testPrefab(2)));
    try std.testing.expectEqual(@as(u32, 1), served.loads);

    try resolveInstances(&whole, &authored, &prefabs, .keep_own);
    try std.testing.expectEqual(@as(usize, 2), whole.count());
    const kept = whole.entity(testUuid(1)).?;
    try std.testing.expectEqual(@as(f32, 1), kept.transform.?.position.x);
    try std.testing.expect(kept.tilemap == null);
    try std.testing.expect(kept.prefab.?.eql(testPrefab(2)));
    try std.testing.expect(whole.entity(testUuid(2)).?.tilemap != null);
}

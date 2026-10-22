//! Prefab instances made whole: a prefab is one entity's components without a place, an instance an
//! entity naming it, with its place and whole-component overrides. `resolve` is the rule,
//! `resolveInstances` applies it to a scene through a cache of prefabs (`Prefabs`).

const std = @import("std");
const core = @import("core");
const asset = @import("asset");
const entities = @import("../entities/entities.zig");
const scene = @import("scene.zig");

const Scene = scene.Scene;
const Entity = scene.Scene.Entity;
const Prefabs = @import("Prefabs.zig");

/// A prefab file's one entity: a scene file holding exactly one (else `error.PrefabNotOneEntity`),
/// which names no prefab itself (`error.NestedPrefab`: nested prefabs are not supported, and are
/// refused rather than half-resolved) and no parent (`error.ParentedPrefab`: where an instance is
/// placed is the instance's own). What `Prefabs` keeps.
pub fn parsePrefab(allocator: std.mem.Allocator, bytes: []const u8, diagnostics: ?*entities.Diagnostics) !Entity {
    var file = try Scene.parse(allocator, bytes, diagnostics);
    defer file.deinit();
    if (file.count() != 1) return error.PrefabNotOneEntity;
    const prefab = file.entity(file.uuids()[0]).?;
    if (prefab.prefab != null) return error.NestedPrefab;
    if (prefab.parent != null) return error.ParentedPrefab;
    return prefab;
}

/// An instance of `prefab` made whole: each component is the instance's own when it has one — an
/// override, whole — and the prefab's otherwise. The one statement of the rule, which
/// `resolveInstances` applies.
///
/// **It completes authored data and spawns nothing**: the result is an `Entity`, what a scene file
/// could have held written out. What it becomes live is the app's.
///
/// `tag`, `prefab` and `parent` are never the prefab's: a tag is one entity's, an instance names its
/// prefab itself, and where it is placed is its own.
pub fn resolve(prefab: Entity, instance: Entity) Entity {
    var whole = instance;
    inline for (@typeInfo(Entity).@"struct".field_names) |name| {
        if (comptime isInstancesOwn(name)) continue;
        if (@field(whole, name) == null) @field(whole, name) = @field(prefab, name);
    }
    return whole;
}

fn isInstancesOwn(comptime name: []const u8) bool {
    return std.mem.eql(u8, name, "tag") or std.mem.eql(u8, name, "prefab") or std.mem.eql(u8, name, "parent");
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
pub fn findInstances(of: *const Scene, prefab: asset.PrefabHandle) Instances {
    return .{ .walk = of.constQuery(&.{.prefab}), .prefab = prefab };
}

/// The uuids of one prefab's instances, in uuid order.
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

fn testPrefab(n: u8) asset.PrefabHandle {
    return .fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

test "an instance takes what it lacks from its prefab, keeps its own, and never its prefab's tag or parent" {
    const prefab: Entity = .{
        .tag = try .fromText("coin"),
        // A prefab file cannot hold one (`parsePrefab`), but the rule is `resolve`'s, so it is tested
        // here, where nothing refused it first.
        .parent = testUuid(7),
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
    // Never the prefab's: a tag, which prefab, and where it is placed from.
    try std.testing.expect(whole.tag == null);
    try std.testing.expect(whole.parent == null);
    try std.testing.expect(whole.prefab.?.eql(testPrefab(1)));
}

test "a prefab file holds exactly one entity, which names no prefab and no parent" {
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
    const parented =
        \\{"format":"egg9.scene","version":2,"entities":[
        \\  {"uuid":"00000000-0000-4000-8000-000000000001","components":{"parent":"00000000-0000-4000-8000-000000000003"}}
        \\]}
    ;
    try std.testing.expectError(error.ParentedPrefab, parsePrefab(std.testing.allocator, parented, null));
}

test "the instances of one prefab are found, and only those" {
    var authored: Scene = .init(std.testing.allocator);
    defer authored.deinit();
    try authored.put(testUuid(1), .{ .prefab = testPrefab(1) });
    try authored.put(testUuid(2), .{ .prefab = testPrefab(2) });
    try authored.put(testUuid(3), .{});
    try authored.put(testUuid(4), .{ .prefab = testPrefab(1) });
    var coins = findInstances(&authored, testPrefab(1));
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
    fn loadPrefab(ctx: *anyopaque, handle: asset.PrefabHandle) core.Assets.Error!void {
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

    // Forgotten — its file changed — it is loaded again at the next ask, and only then.
    prefabs.forget(TestPrefabAssets.coin);
    try resolveInstances(&whole, &authored, &prefabs, .fail);
    try resolveInstances(&whole, &authored, &prefabs, .fail);
    try std.testing.expectEqual(@as(u32, 2), served.loads);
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

test "running out of memory while loading a prefab is not kept as the prefab's answer" {
    var served: TestPrefabAssets = .{};
    // The first allocation is the cache's entry; the second, the parse's, fails.
    var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{ .fail_index = 1 });
    var prefabs: Prefabs = .init(failing.allocator(), served.assets());
    defer prefabs.deinit();

    try std.testing.expectError(error.OutOfMemory, prefabs.get(TestPrefabAssets.coin));
    // Asked again with memory to spare, the prefab is loaded and had; a kept failure would answer
    // `OutOfMemory` again without reading the file.
    failing.fail_index = std.math.maxInt(usize);
    const coin = try prefabs.get(TestPrefabAssets.coin);
    try std.testing.expect(coin.tilemap != null);
    try std.testing.expectEqual(@as(u32, 2), served.loads);
}

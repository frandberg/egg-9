//! Prefab instances as the editor shows and edits them. The scene being edited keeps each instance as
//! authored — its prefab, its place and its overrides — which is what is saved, diffed for undo and
//! copied. What is drawn, picked and outlined is `Document.resolved`: every instance made whole by the
//! engine's own resolution (`engine.scene.resolveInstances`, keeping an instance whose prefab cannot be
//! had as its own components), so the editor shows what the game will load.
//!
//! Overrides are whole components, as the engine's rule takes them: `override` copies one of the
//! prefab's into the instance, which then keeps it whatever the prefab does; `revert` drops it, and
//! the prefab's shows again.
//!
//! The prefabs come through the engine's cache (`engine.scene.Prefabs`), loaded once each through the
//! editor's assets, which read them from their source files (`assets/SourceAssets.zig`).

const std = @import("std");
const engine = @import("egg-9");
const assets_overlay = @import("../assets/assets_overlay.zig");

const Scene = engine.scene.Scene;
const Entity = engine.scene.Scene.Entity;
const EntityUuid = engine.asset.EntityUuid;
const PrefabHandle = engine.asset.PrefabHandle;
const Prefabs = engine.scene.Prefabs;

/// Whether `component` on the instance `uuid` comes from its prefab: the prefab has one and the
/// instance does not. What the inspector shows read-only, with "Override".
pub fn isFromPrefab(scene: *const Scene, prefabs: *Prefabs, uuid: EntityUuid, comptime component: Scene.Component) bool {
    const prefab = findPrefab(scene, prefabs, uuid) orelse return false;
    return @field(prefab, @tagName(component)) != null and !scene.has(uuid, component);
}

/// Whether the instance `uuid`'s own `component` overrides one its prefab has. What the inspector marks
/// with "Revert to prefab".
pub fn isOverride(scene: *const Scene, prefabs: *Prefabs, uuid: EntityUuid, comptime component: Scene.Component) bool {
    const prefab = findPrefab(scene, prefabs, uuid) orelse return false;
    return @field(prefab, @tagName(component)) != null and scene.has(uuid, component);
}

/// For each of `uuids` whose `component` comes from its prefab, the prefab's copied into it: an
/// override, which it keeps whatever the prefab later holds.
pub fn override(scene: *Scene, prefabs: *Prefabs, uuids: []const EntityUuid, comptime component: Scene.Component) !void {
    for (uuids) |uuid| {
        if (!isFromPrefab(scene, prefabs, uuid, component)) continue;
        const prefab = findPrefab(scene, prefabs, uuid).?;
        try scene.add(uuid, component, @field(prefab, @tagName(component)).?);
    }
}

/// For each of `uuids` whose own `component` overrides its prefab's, the override dropped, so the
/// prefab's shows again. A component the prefab does not have is the instance's alone, and stays.
pub fn revert(scene: *Scene, prefabs: *Prefabs, uuids: []const EntityUuid, comptime component: Scene.Component) void {
    for (uuids) |uuid| {
        if (isOverride(scene, prefabs, uuid, component)) _ = scene.remove(uuid, component);
    }
}

/// The prefab `uuid` is an instance of, or `null` for an entity that is none, or one whose prefab
/// cannot be had.
pub fn findPrefab(scene: *const Scene, prefabs: *Prefabs, uuid: EntityUuid) ?Entity {
    const entity = scene.entity(uuid) orelse return null;
    const prefab = prefabs.get(entity.prefab orelse return null) catch return null;
    return prefab.rootDefinition();
}

/// One prefab, a map drawn and collided, served as a file to the cache a test's `prefabs` is — so the
/// engine's own loading and parsing are what the tests go through.
const OnePrefab = struct {
    const handle: PrefabHandle = .fromInt(0x00000000_0000_4000_8000_0000000000c1);
    const map: engine.asset.TilemapHandle = .fromInt(0x00000000_0000_4000_8000_0000000000a1);
    const file =
        \\{"format":"egg9.scene","version":2,"entities":[{"uuid":"00000000-0000-4000-8000-0000000000c1","components":{
        \\  "tilemap":{"map":"00000000-0000-4000-8000-0000000000a1"},
        \\  "tilemap_collider":{"map":"00000000-0000-4000-8000-0000000000a1"}}}]}
    ;
    const vtab = assets_overlay.fake(struct {
        pub fn loadPrefab(_: *anyopaque, wanted: PrefabHandle) anyerror!void {
            if (!wanted.eql(handle)) return error.AssetNotFound;
        }
        pub fn prefabBytes(_: *anyopaque, wanted: PrefabHandle) ?[]const u8 {
            return if (wanted.eql(handle)) file else null;
        }
        pub fn unload(_: *anyopaque, _: engine.asset.Handle) void {}
    });
    var context: u8 = 0;

    fn prefabs() Prefabs {
        return .init(std.testing.allocator, .{ .ctx = &context, .vtab = &vtab });
    }
};

fn testUuid(n: u8) EntityUuid {
    return .fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

test "an override copies the prefab's component in, and a revert drops it again" {
    var prefabs = OnePrefab.prefabs();
    defer prefabs.deinit();
    var authored: Scene = .init(std.testing.allocator);
    defer authored.deinit();
    try authored.put(testUuid(1), .{ .prefab = OnePrefab.handle });
    try authored.put(testUuid(2), .{});
    const both = [_]EntityUuid{ testUuid(1), testUuid(2) };

    try std.testing.expect(isFromPrefab(&authored, &prefabs, testUuid(1), .tilemap));
    try override(&authored, &prefabs, &both, .tilemap);
    try std.testing.expect(authored.get(testUuid(1), .tilemap).?.map.eql(OnePrefab.map));
    try std.testing.expect(isOverride(&authored, &prefabs, testUuid(1), .tilemap));
    // Not an instance: nothing to override from.
    try std.testing.expect(!authored.has(testUuid(2), .tilemap));

    revert(&authored, &prefabs, &both, .tilemap);
    try std.testing.expect(!authored.has(testUuid(1), .tilemap));
    try std.testing.expect(isFromPrefab(&authored, &prefabs, testUuid(1), .tilemap));
}

test "a component the prefab does not have is the instance's own, and a revert keeps it" {
    var prefabs = OnePrefab.prefabs();
    defer prefabs.deinit();
    var authored: Scene = .init(std.testing.allocator);
    defer authored.deinit();
    try authored.put(testUuid(1), .{ .prefab = OnePrefab.handle, .transform = .{ .position = .{ .x = 1, .y = 0, .z = 0 } } });
    try std.testing.expect(!isOverride(&authored, &prefabs, testUuid(1), .transform));
    revert(&authored, &prefabs, &.{testUuid(1)}, .transform);
    try std.testing.expect(authored.has(testUuid(1), .transform));
}

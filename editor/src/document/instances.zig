//! Prefab instances as the editor shows and edits them. The scene being edited keeps each instance as
//! authored — its prefab, its place and its overrides — which is what is saved, diffed for undo and
//! copied. What is drawn, picked and outlined is `view`: every instance made whole, by the engine's own
//! rule (`engine.scene.resolve`), so the editor shows what the game will load.
//!
//! Overrides are whole components, as the engine's rule takes them: `override` copies one of the
//! prefab's into the instance, which then keeps it whatever the prefab does; `revert` drops it, and
//! the prefab's shows again.
//!
//! `prefabs` is anything with `get(PrefabHandle) ?Entity` — `Prefabs`, or a test's fake.

const std = @import("std");
const engine = @import("egg-9");

const Scene = engine.scene.Scene;
const Entity = engine.scene.Entity;
const EntityUuid = engine.asset.EntityUuid;
const PrefabHandle = engine.asset.PrefabHandle;

/// `authored` with every instance made whole, into `into`, which is emptied first. An instance whose
/// prefab cannot be had is shown as its own components. Rebuilt rather than patched: a scene of a few
/// hundred entities is a few hundred plain copies.
pub fn view(authored: *const Scene, prefabs: anytype, into: *Scene) !void {
    const allocator = into.allocator;
    into.deinit();
    into.* = .init(allocator);
    for (authored.uuids()) |uuid| {
        var entity = authored.entity(uuid).?;
        if (entity.prefab) |handle| if (prefabs.get(handle)) |prefab| {
            entity = engine.scene.resolve(prefab, entity);
        };
        try into.put(uuid, entity);
    }
}

/// Whether `component` on the instance `uuid` comes from its prefab: the prefab has one and the
/// instance does not. What the inspector shows read-only, with "Override".
pub fn fromPrefab(scene: *const Scene, prefabs: anytype, uuid: EntityUuid, comptime component: Scene.Component) bool {
    const prefab = prefabOf(scene, prefabs, uuid) orelse return false;
    return @field(prefab, @tagName(component)) != null and !scene.has(uuid, component);
}

/// Whether the instance `uuid`'s own `component` overrides one its prefab has. What the inspector marks
/// with "Revert to prefab".
pub fn overrides(scene: *const Scene, prefabs: anytype, uuid: EntityUuid, comptime component: Scene.Component) bool {
    const prefab = prefabOf(scene, prefabs, uuid) orelse return false;
    return @field(prefab, @tagName(component)) != null and scene.has(uuid, component);
}

/// For each of `uuids` whose `component` comes from its prefab, the prefab's copied into it: an
/// override, which it keeps whatever the prefab later holds.
pub fn override(scene: *Scene, prefabs: anytype, uuids: []const EntityUuid, comptime component: Scene.Component) !void {
    for (uuids) |uuid| {
        if (!fromPrefab(scene, prefabs, uuid, component)) continue;
        const prefab = prefabOf(scene, prefabs, uuid).?;
        try scene.add(uuid, component, @field(prefab, @tagName(component)).?);
    }
}

/// For each of `uuids` whose own `component` overrides its prefab's, the override dropped, so the
/// prefab's shows again. A component the prefab does not have is the instance's alone, and stays.
pub fn revert(scene: *Scene, prefabs: anytype, uuids: []const EntityUuid, comptime component: Scene.Component) void {
    for (uuids) |uuid| {
        if (overrides(scene, prefabs, uuid, component)) _ = scene.remove(uuid, component);
    }
}

/// The prefab `uuid` is an instance of, or `null` for an entity that is none, or one whose prefab
/// cannot be had.
pub fn prefabOf(scene: *const Scene, prefabs: anytype, uuid: EntityUuid) ?Entity {
    const entity = scene.entity(uuid) orelse return null;
    return prefabs.get(entity.prefab orelse return null);
}

/// One prefab, a map drawn and collided, as a test's `prefabs`.
const OnePrefab = struct {
    const handle: PrefabHandle = .fromInt(0x00000000_0000_4000_8000_0000000000c1);
    const map: engine.asset.TilemapHandle = .fromInt(0x00000000_0000_4000_8000_0000000000a1);
    pub fn get(_: OnePrefab, wanted: PrefabHandle) ?Entity {
        if (!wanted.eql(handle)) return null;
        return .{ .tilemap = .{ .map = map }, .tilemap_collider = .{ .map = map } };
    }
};

fn testUuid(n: u8) EntityUuid {
    return .fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

test "the view makes each instance whole and leaves every other entity as it is" {
    var authored: Scene = .init(std.testing.allocator);
    defer authored.deinit();
    const other_map: engine.asset.TilemapHandle = .fromInt(0x00000000_0000_4000_8000_0000000000b2);
    try authored.put(testUuid(1), .{ .prefab = OnePrefab.handle });
    try authored.put(testUuid(2), .{ .prefab = OnePrefab.handle, .tilemap = .{ .map = other_map } });
    try authored.put(testUuid(3), .{ .tilemap = .{ .map = other_map } });
    var shown: Scene = .init(std.testing.allocator);
    defer shown.deinit();

    try view(&authored, OnePrefab{}, &shown);
    try std.testing.expect(shown.entity(testUuid(1)).?.tilemap_collider.?.map.eql(OnePrefab.map));
    try std.testing.expect(shown.entity(testUuid(2)).?.tilemap.?.map.eql(other_map));
    try std.testing.expect(shown.entity(testUuid(3)).?.tilemap_collider == null);
    // The authored scene is untouched: what is saved stays the instance as written.
    try std.testing.expect(authored.entity(testUuid(1)).?.tilemap == null);
}

test "an override copies the prefab's component in, and a revert drops it again" {
    var authored: Scene = .init(std.testing.allocator);
    defer authored.deinit();
    try authored.put(testUuid(1), .{ .prefab = OnePrefab.handle });
    try authored.put(testUuid(2), .{});
    const both = [_]EntityUuid{ testUuid(1), testUuid(2) };

    try std.testing.expect(fromPrefab(&authored, OnePrefab{}, testUuid(1), .tilemap));
    try override(&authored, OnePrefab{}, &both, .tilemap);
    try std.testing.expect(authored.get(testUuid(1), .tilemap).?.map.eql(OnePrefab.map));
    try std.testing.expect(overrides(&authored, OnePrefab{}, testUuid(1), .tilemap));
    // Not an instance: nothing to override from.
    try std.testing.expect(!authored.has(testUuid(2), .tilemap));

    revert(&authored, OnePrefab{}, &both, .tilemap);
    try std.testing.expect(!authored.has(testUuid(1), .tilemap));
    try std.testing.expect(fromPrefab(&authored, OnePrefab{}, testUuid(1), .tilemap));
}

test "a component the prefab does not have is the instance's own, and a revert keeps it" {
    var authored: Scene = .init(std.testing.allocator);
    defer authored.deinit();
    try authored.put(testUuid(1), .{ .prefab = OnePrefab.handle, .transform = .{ .position = .{ .x = 1, .y = 0, .z = 0 } } });
    try std.testing.expect(!overrides(&authored, OnePrefab{}, testUuid(1), .transform));
    revert(&authored, OnePrefab{}, &.{testUuid(1)}, .transform);
    try std.testing.expect(authored.has(testUuid(1), .transform));
}

//! Prefab instances as the editor edits them: authored in `Document.scene` — an instance and the
//! override entries of its entities (`engine.scene2d.OverrideEntry`) — and drawn from `Document.resolved`
//! (`editor/CLAUDE.md`, Prefab instances).
//!
//! **Every entity a prefab gave values to is edited alike** — an instance or an entity under one: what
//! its prefabs give it is its `Origin`'s `inherited`, and its own components are on its **own** authored
//! entity — the instance itself, or its override entry, made the first time one of its components is
//! overridden. `override` copies a component from what is inherited into its own, which then keeps it
//! whatever the prefab does; `revert` drops it, and an entry left with nothing to override goes too.

const std = @import("std");
const engine = @import("egg-9");
const assets_overlay = @import("../assets/assets_overlay.zig");

const Scene2D = engine.scene2d.Scene2D;
const Entity = engine.scene2d.Scene2D.Entity;
const EntityUuid = engine.asset.EntityUuid;
const PrefabHandle = engine.asset.PrefabHandle;
const Resolution = engine.scene2d.Resolution;

/// Whether `component` on `uuid` comes from its prefabs: they give one and its own entity has none.
/// What the inspector shows read-only, with "Override".
pub fn isFromPrefab(scene: *const Scene2D, resolution: *const Resolution, uuid: EntityUuid, comptime component: Scene2D.Component) bool {
    if (comptime !engine.scene2d.isOverridable(component)) return false;
    const origin = resolution.origins.get(uuid) orelse return false;
    if (@field(origin.inherited, @tagName(component)) == null) return false;
    const own = findOwn(scene, resolution, uuid) orelse return true;
    return !scene.has(own, component);
}

/// Whether `uuid`'s own `component` overrides one its prefabs give. What the inspector marks with
/// "Revert" and "Apply".
pub fn isOverride(scene: *const Scene2D, resolution: *const Resolution, uuid: EntityUuid, comptime component: Scene2D.Component) bool {
    if (comptime !engine.scene2d.isOverridable(component)) return false;
    const origin = resolution.origins.get(uuid) orelse return false;
    if (@field(origin.inherited, @tagName(component)) == null) return false;
    const own = findOwn(scene, resolution, uuid) orelse return false;
    return scene.has(own, component);
}

/// For each of `uuids` whose `component` comes from its prefabs, theirs copied into its own entity —
/// its override entry made first, under a fresh uuid, if it has none: an override, which it keeps
/// whatever the prefabs later hold.
pub fn override(scene: *Scene2D, resolution: *Resolution, random: std.Random, uuids: []const EntityUuid, comptime component: Scene2D.Component) (engine.scene.storage.AddError || engine.scene.storage.PutError)!void {
    for (uuids) |uuid| {
        if (!isFromPrefab(scene, resolution, uuid, component)) continue;
        const inherited = @field(resolution.origins.get(uuid).?.inherited, @tagName(component)).?;
        try scene.add(try ensureOwn(scene, resolution, random, uuid), component, inherited);
    }
}

/// For each of `uuids` whose own `component` overrides its prefabs', the override dropped, so theirs
/// shows again; an override entry left overriding nothing is removed. A component its prefabs do not
/// give is its own alone, and stays.
pub fn revert(scene: *Scene2D, resolution: *Resolution, uuids: []const EntityUuid, comptime component: Scene2D.Component) void {
    for (uuids) |uuid| {
        if (!isOverride(scene, resolution, uuid, component)) continue;
        const own = findOwn(scene, resolution, uuid).?;
        _ = scene.remove(own, component);
        if (isEmptyEntry(scene, own)) {
            _ = scene.destroy(own);
            resolution.origins.getPtr(uuid).?.entry = null;
        }
    }
}

/// The authored entity holding `uuid`'s own components: `uuid` itself when the scene has it — an
/// entity, or an instance — or the override entry of an instance's entity, `null` while it has none.
pub fn findOwn(scene: *const Scene2D, resolution: *const Resolution, uuid: EntityUuid) ?EntityUuid {
    if (scene.contains(uuid)) return uuid;
    const origin = resolution.origins.get(uuid) orelse return null;
    return origin.entry;
}

/// Whether `uuid` is an entity an instance made, rather than one the scene holds: its values and its
/// place in the tree its prefab's.
pub fn isInstanceEntity(scene: *const Scene2D, resolution: *const Resolution, uuid: EntityUuid) bool {
    return !scene.contains(uuid) and resolution.origins.contains(uuid);
}

/// `component` removed from `uuid`'s own entity, whether its prefabs give one or not — an override
/// entry left overriding nothing removed with it.
pub fn removeOwn(scene: *Scene2D, resolution: *Resolution, uuid: EntityUuid, comptime component: Scene2D.Component) void {
    const own = findOwn(scene, resolution, uuid) orelse return;
    _ = scene.remove(own, component);
    if (isEmptyEntry(scene, own)) {
        _ = scene.destroy(own);
        if (resolution.origins.getPtr(uuid)) |origin| origin.entry = null;
    }
}

/// `uuid`'s own entity, its override entry made if it has none: where a component added to an
/// instance's entity goes.
pub fn ensureOwn(scene: *Scene2D, resolution: *Resolution, random: std.Random, uuid: EntityUuid) engine.scene.storage.PutError!EntityUuid {
    if (findOwn(scene, resolution, uuid)) |own| return own;
    const origin = resolution.origins.getPtr(uuid).?;
    const entry = try scene.create(random, .{ .override_entry = .{ .instance = origin.instance, .path = origin.path } });
    origin.entry = entry;
    return entry;
}

/// Whether `uuid` is an override entry overriding nothing.
fn isEmptyEntry(scene: *const Scene2D, uuid: EntityUuid) bool {
    const entity = scene.entity(uuid) orelse return false;
    const entry = entity.override_entry orelse return false;
    return engine.scene.storage.eql(Entity, entity, .{ .override_entry = entry });
}

/// The override entries of the instances `instances` in `scene`, appended to `out`: what goes with an
/// instance wherever it goes — copied with it, deleted with it.
pub fn appendEntriesOf(allocator: std.mem.Allocator, scene: *const Scene2D, instances: []const EntityUuid, out: *std.ArrayList(EntityUuid)) std.mem.Allocator.Error!void {
    var entries = scene.constQuery(&.{.override_entry});
    while (entries.next()) |entry| {
        for (instances) |instance| {
            if (!entry.override_entry.instance.eql(instance)) continue;
            try out.append(allocator, entry.uuid);
            break;
        }
    }
}

/// A prefab of a map drawn and collided, with a `light` entity under its root, served as a file to
/// the cache — so the engine's own loading and resolution are what the tests go through.
const OnePrefab = struct {
    const handle: PrefabHandle = .fromInt(0x00000000_0000_4000_8000_0000000000c1);
    const map: engine.asset.TilemapHandle = .fromInt(0x00000000_0000_4000_8000_0000000000a1);
    const light: engine.asset.PrefabEntity = .{ .prefab = handle, .uuid = .fromInt(0x00000000_0000_4000_8000_0000000000c3) };
    const file =
        \\{"format":"egg9.scene2d","version":2,"entities":[
        \\  {"uuid":"00000000-0000-4000-8000-0000000000c2","components":{
        \\    "tilemap":{"map":"00000000-0000-4000-8000-0000000000a1"},
        \\    "tilemap_collider":{"map":"00000000-0000-4000-8000-0000000000a1"}}},
        \\  {"uuid":"00000000-0000-4000-8000-0000000000c3","components":{"tag":"light","parent":"00000000-0000-4000-8000-0000000000c2",
        \\    "light":{"color":{"r":1,"g":1,"b":1,"a":1},"intensity":1,"kind":{"point":{"radius":3,"falloff":2,"height":1}}}}}]}
    ;
    const vtab = assets_overlay.fake(struct {
        pub fn loadPrefab(_: *anyopaque, wanted: PrefabHandle) anyerror!void {
            if (!wanted.eql(handle)) return error.AssetNotFound;
        }
        pub fn wait(_: *anyopaque, _: engine.asset.Handle) anyerror!void {}
        pub fn prefabBytes(_: *anyopaque, wanted: PrefabHandle) ?[]const u8 {
            return if (wanted.eql(handle)) file else null;
        }
        pub fn unload(_: *anyopaque, _: engine.asset.Handle) void {}
    });
    var context: u8 = 0;

    fn prefabs() engine.scene2d.Prefabs {
        return .init(std.testing.allocator, .{ .ctx = &context, .vtab = &vtab });
    }
};

fn testUuid(n: u8) EntityUuid {
    return .fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

/// A scene of an instance of `OnePrefab` and an entity that is none, resolved.
const Fixture = struct {
    prefabs: engine.scene2d.Prefabs,
    authored: Scene2D,
    resolved: Scene2D,
    resolution: Resolution = .{},

    fn init(self: *Fixture) !void {
        self.* = .{ .prefabs = OnePrefab.prefabs(), .authored = .init(std.testing.allocator), .resolved = .init(std.testing.allocator) };
        try self.authored.put(testUuid(1), .{ .prefab = OnePrefab.handle });
        try self.authored.put(testUuid(2), .{});
        try self.resolve();
    }

    fn resolve(self: *Fixture) !void {
        try engine.scene2d.resolveInstances(&self.resolved, &self.authored, &self.prefabs, .keep_own, &self.resolution);
    }

    fn deinit(self: *Fixture) void {
        self.resolution.deinit(std.testing.allocator);
        self.resolved.deinit();
        self.authored.deinit();
        self.prefabs.deinit();
    }
};

test "an override copies the prefab's component in, and a revert drops it again" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const both = [_]EntityUuid{ testUuid(1), testUuid(2) };
    var prng: std.Random.DefaultPrng = .init(1);

    try std.testing.expect(isFromPrefab(&fixture.authored, &fixture.resolution, testUuid(1), .tilemap));
    try override(&fixture.authored, &fixture.resolution, prng.random(), &both, .tilemap);
    try std.testing.expect(fixture.authored.get(testUuid(1), .tilemap).?.map.eql(OnePrefab.map));
    try std.testing.expect(isOverride(&fixture.authored, &fixture.resolution, testUuid(1), .tilemap));
    // Not an instance: nothing to override from.
    try std.testing.expect(!fixture.authored.has(testUuid(2), .tilemap));

    revert(&fixture.authored, &fixture.resolution, &both, .tilemap);
    try std.testing.expect(!fixture.authored.has(testUuid(1), .tilemap));
    try std.testing.expect(isFromPrefab(&fixture.authored, &fixture.resolution, testUuid(1), .tilemap));
}

test "an entity under an instance is overridden through an entry made for it, removed once it overrides nothing" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    var prng: std.Random.DefaultPrng = .init(1);
    const light = engine.scene2d.deriveInstanceEntity(testUuid(1), OnePrefab.light);
    try std.testing.expect(isInstanceEntity(&fixture.authored, &fixture.resolution, light));
    try std.testing.expect(isFromPrefab(&fixture.authored, &fixture.resolution, light, .light));
    try std.testing.expectEqual(@as(?EntityUuid, null), findOwn(&fixture.authored, &fixture.resolution, light));

    try override(&fixture.authored, &fixture.resolution, prng.random(), &.{light}, .light);
    const entry = findOwn(&fixture.authored, &fixture.resolution, light).?;
    const named = fixture.authored.get(entry, .override_entry).?;
    try std.testing.expect(engine.scene2d.deriveNestedInstanceEntity(named.instance, named.path.constSlice()).eql(light));
    fixture.authored.get(entry, .light).?.intensity = 4;
    // Resolved again, the entity has the override, and the entry is still its own.
    try fixture.resolve();
    try std.testing.expectEqual(@as(f32, 4), fixture.resolved.get(light, .light).?.intensity);
    try std.testing.expect(isOverride(&fixture.authored, &fixture.resolution, light, .light));
    // Copied and deleted with its instance.
    var entries: std.ArrayList(EntityUuid) = .empty;
    defer entries.deinit(std.testing.allocator);
    try appendEntriesOf(std.testing.allocator, &fixture.authored, &.{testUuid(1)}, &entries);
    try std.testing.expectEqual(1, entries.items.len);

    revert(&fixture.authored, &fixture.resolution, &.{light}, .light);
    try std.testing.expect(!fixture.authored.contains(entry));
    try fixture.resolve();
    try std.testing.expectEqual(@as(f32, 1), fixture.resolved.get(light, .light).?.intensity);
}

test "an instance's entity's own component removed takes its entry with it once the entry overrides nothing" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    var prng: std.Random.DefaultPrng = .init(1);
    const light = engine.scene2d.deriveInstanceEntity(testUuid(1), OnePrefab.light);
    try override(&fixture.authored, &fixture.resolution, prng.random(), &.{light}, .light);
    const entry = findOwn(&fixture.authored, &fixture.resolution, light).?;
    // A component of its own beside the override: the prefab gives it no shape.
    try fixture.authored.set(entry, .shape, .{});
    removeOwn(&fixture.authored, &fixture.resolution, light, .light);
    // Still holding the shape: kept.
    try std.testing.expect(fixture.authored.contains(entry));
    removeOwn(&fixture.authored, &fixture.resolution, light, .shape);
    try std.testing.expect(!fixture.authored.contains(entry));
    try std.testing.expectEqual(@as(?EntityUuid, null), fixture.resolution.origins.get(light).?.entry);
}

test "where an instance's entity hangs is never overridden, though its prefab gives it a parent" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    var prng: std.Random.DefaultPrng = .init(1);
    const light = engine.scene2d.deriveInstanceEntity(testUuid(1), OnePrefab.light);
    try std.testing.expect(fixture.resolution.origins.get(light).?.inherited.parent != null);
    try std.testing.expect(!isFromPrefab(&fixture.authored, &fixture.resolution, light, .parent));
    try override(&fixture.authored, &fixture.resolution, prng.random(), &.{light}, .parent);
    try std.testing.expectEqual(@as(?EntityUuid, null), findOwn(&fixture.authored, &fixture.resolution, light));
}

test "a component the prefab does not have is the instance's own, and a revert keeps it" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    try fixture.authored.set(testUuid(1), .transform, .{ .position = .{ .x = 1, .y = 0, .z = 0 } });
    try fixture.resolve();
    try std.testing.expect(!isOverride(&fixture.authored, &fixture.resolution, testUuid(1), .transform));
    revert(&fixture.authored, &fixture.resolution, &.{testUuid(1)}, .transform);
    try std.testing.expect(fixture.authored.has(testUuid(1), .transform));
}

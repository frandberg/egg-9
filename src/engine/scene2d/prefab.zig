//! Prefab instances made whole. A prefab is a tree of **prefab entities** without a place — a root and
//! the entities under it, any of which may itself be an instance of another prefab — and an instance is
//! an entity of a scene naming one, with its place and whole-component overrides. Resolving an instance
//! merges its prefab's root into it (`resolve`) and puts one entity under it for each prefab entity
//! below the root, each under a uuid derived from the instance and the prefab entity
//! (`deriveInstanceEntity`), a nested instance resolved in turn; then the file's override entries
//! (`OverrideEntry`) are applied over what the prefabs gave. `resolveInstances` does it for a scene,
//! through a cache of prefabs (`Prefabs`).

const std = @import("std");
const core = @import("core");
const asset = @import("asset");
const utils = @import("utils");
const storage = @import("../scene/storage/storage.zig");
const scene = @import("scene2d.zig");

const Scene2D = scene.Scene2D;
const Entity = scene.Scene2D.Entity;
const EntityUuid = asset.EntityUuid;
const PrefabEntityUuid = asset.PrefabEntityUuid;
const Prefabs = @import("Prefabs.zig");
const OverrideEntry = @import("OverrideEntry.zig");
const tags = @import("../scene/tags.zig");
const GameComponents = @import("../scene/GameComponents.zig");

/// A prefab as its file holds it: its entities, the nested instances among them and their override
/// entries, all checked (`checkPrefab`), keyed in the file as any file's entities are. What `Prefabs`
/// keeps.
pub const Prefab = struct {
    file: Scene2D,
    /// The entity no other is under: what an instance's own components override.
    root: EntityUuid,

    pub fn deinit(self: *Prefab) void {
        self.file.deinit();
    }

    /// The root's components.
    pub fn rootEntity(self: *const Prefab) Entity {
        return self.file.entity(self.root).?;
    }
};

/// A prefab file, parsed and checked (`checkPrefab`). The caller owns it.
/// What `findPrefabRoot` refuses: a file of more than one root, or of none.
pub const RootError = error{ PrefabRootRepeated, PrefabWithoutRoot };

/// What `checkPrefab` refuses: settings, a root that is a variant, tagged or placed, an entity
/// untagged or under a parent the file lacks or a cycle, names two entities share, the root's and the
/// override entries'.
pub const CheckError = std.mem.Allocator.Error || RootError || OverrideEntry.CheckError || error{
    PrefabWithSettings,
    PrefabVariant,
    PrefabRootTagged,
    PrefabRootPlaced,
    PrefabEntityUntagged,
    ParentUnknown,
    ParentCycle,
    PrefabEntityNameShared,
};

/// What `parsePrefab` fails with: reading the file, and `CheckError`.
pub const ParseError = storage.LoadError || CheckError;

/// What resolving instances fails with: a prefab that cannot be had (`Prefabs.LoadError`), one that
/// includes itself or nests past a path's room, adding what it makes, and an entity whose game
/// components, its own over its prefab's, are more than one holds (`GameComponents.Error`).
pub const ResolveError = Prefabs.LoadError || storage.PutError || GameComponents.Error || error{ PrefabCycle, PrefabTooDeep };

/// What `findInstanceEntity` refuses: an instance the scene lacks, or one of another prefab.
pub const FindInstanceEntityError = error{ EntityUnknown, InstanceOfAnotherPrefab };

pub fn parsePrefab(allocator: std.mem.Allocator, bytes: []const u8, diagnostics: ?*storage.Diagnostics) ParseError!Prefab {
    var file = try Scene2D.parse(allocator, bytes, diagnostics);
    errdefer file.deinit();
    const root = try checkPrefab(allocator, &file);
    return .{ .file = file, .root = root };
}

/// A prefab file's rules, and its root (`findPrefabRoot`). The root has no tag, transform or prefab:
/// an instance supplies its own tag and place (`error.PrefabRootTagged`, `error.PrefabRootPlaced`), and
/// a root that is another prefab's instance would be a variant, which is not built
/// (`error.PrefabVariant`). Every other entity hangs from an entity of the file without a cycle
/// (`error.ParentUnknown`, `error.ParentCycle`) and has a tag — its name in the prefab, what code finds
/// an instance's entity by — that no other shares (`error.PrefabEntityUntagged`,
/// `error.PrefabEntityNameShared`, as `findTagConflicts` finds). Override entries keep their own rules
/// (`checkOverrides`). A prefab is entities, not a scene: it holds no settings
/// (`error.PrefabWithSettings`). `allocator` is for the check alone.
pub fn checkPrefab(allocator: std.mem.Allocator, file: *const Scene2D) CheckError!EntityUuid {
    if (!storage.eql(scene.Settings, file.settings, .{})) return error.PrefabWithSettings;
    try OverrideEntry.checkOverrides(file);
    const root = try findPrefabRoot(file);
    const top = file.entity(root).?;
    if (top.prefab != null) return error.PrefabVariant;
    if (top.tag != null) return error.PrefabRootTagged;
    if (top.transform != null) return error.PrefabRootPlaced;
    for (file.uuids()) |uuid| {
        if (file.isOverrideEntry(uuid) or uuid.eql(root)) continue;
        if (!file.has(uuid, .tag)) return error.PrefabEntityUntagged;
        // Up through entities of the file, never more steps than there are: a cycle comes back.
        var at = uuid;
        var steps: usize = 0;
        while (file.constGet(at, .parent)) |above| : (steps += 1) {
            if (steps > file.count()) return error.ParentCycle;
            if (!file.contains(above.*) or file.isOverrideEntry(above.*)) return error.ParentUnknown;
            at = above.*;
        }
    }
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    if ((try tags.findTagConflicts(Scene2D, arena.allocator(), file)).len > 0) return error.PrefabEntityNameShared;
    return root;
}

/// A prefab file's root: its one entity with no parent that is not an override entry.
/// `error.PrefabWithoutRoot` when it has none, `error.PrefabRootRepeated` when more than one.
pub fn findPrefabRoot(file: *const Scene2D) RootError!EntityUuid {
    var root: ?EntityUuid = null;
    for (file.uuids()) |uuid| {
        if (file.isOverrideEntry(uuid) or file.has(uuid, .parent)) continue;
        if (root != null) return error.PrefabRootRepeated;
        root = uuid;
    }
    return root orelse error.PrefabWithoutRoot;
}

/// The uuid of the entity the prefab entity `entity` makes in the instance `instance`: the same on
/// every load, distinct per instance. With the names the build generates for a prefab's entities, what
/// a game finds an instance's entity by: `deriveInstanceEntity(coin_3, asset_names.coin_entities.glow)`.
/// It does not check that `instance` is an instance of `entity.prefab` — it is given a uuid, not a
/// scene; `findInstanceEntity` does.
pub fn deriveInstanceEntity(instance: EntityUuid, entity: asset.PrefabEntity) EntityUuid {
    return deriveNestedInstanceEntity(instance, &.{entity.uuid});
}

/// The uuid of the entity made from the prefab entities `path`, in turn, of the instance `instance`:
/// `deriveInstanceEntity` once per prefab on the way down, through nested instances. What an override
/// entry names (`OverrideEntry`).
pub fn deriveNestedInstanceEntity(instance: EntityUuid, path: []const PrefabEntityUuid) EntityUuid {
    var uuid = instance;
    for (path) |entity| uuid = EntityUuid.derive(uuid, entity);
    return uuid;
}

/// The entity the prefab entity `entity` makes in the instance `instance` of the resolved scene `of`:
/// `deriveInstanceEntity`, checked. `error.EntityUnknown` when `instance`, or the entity, is not in
/// `of` — a prefab that has no such entity, whatever names were generated for it — and
/// `error.InstanceOfAnotherPrefab` when `instance` is not an instance of `entity.prefab`: a crate's
/// uuid with a coin's glow.
pub fn findInstanceEntity(of: *const Scene2D, instance: EntityUuid, entity: asset.PrefabEntity) FindInstanceEntityError!EntityUuid {
    if (!of.contains(instance)) return error.EntityUnknown;
    const prefab = of.constGet(instance, .prefab) orelse return error.InstanceOfAnotherPrefab;
    if (!prefab.eql(entity.prefab)) return error.InstanceOfAnotherPrefab;
    const made = deriveInstanceEntity(instance, entity);
    if (!of.contains(made)) return error.EntityUnknown;
    return made;
}

/// An instance of `prefab` made whole: each component the prefab may give is the instance's own when
/// it has one — an override, whole — and the prefab's otherwise; the rest are the instance's alone
/// (`isOverridable`). Its game components are the prefab's, each the instance has put over it whole
/// (`GameComponents.merge`), and `error.CapacityExceeded` when together they are more than one holds.
///
/// **It completes authored data and spawns nothing**: the result is an `Entity`, what a scene file
/// could have held written out. What it becomes live is the app's.
pub fn resolve(prefab: Entity, instance: Entity) GameComponents.Error!Entity {
    return putOver(prefab, instance, instance);
}

/// Whether a prefab gives `component` to what it makes, and an override replaces it whole. Not `tag`,
/// `prefab`, `parent` or `override_entry`: a tag is one entity's, an instance names its prefab itself,
/// where an entity is placed is its own, and an override entry is a file's.
pub fn isOverridable(comptime component: Scene2D.Component) bool {
    return switch (component) {
        .tag, .prefab, .parent, .override_entry => false,
        else => true,
    };
}

/// `entity` with each component `entry` has put over its own, whole: an override entry applied. What
/// is not overridable stays `entity`'s.
fn override(entity: Entity, entry: Entity) GameComponents.Error!Entity {
    return putOver(entity, entry, entity);
}

/// Each overridable component `above`'s when it has one and `below`'s otherwise — the game's merged,
/// one game component at a time — and every other one `own`'s.
fn putOver(below: Entity, above: Entity, own: Entity) GameComponents.Error!Entity {
    var whole = own;
    inline for (comptime std.enums.values(Scene2D.Component)) |component| {
        if (comptime !isOverridable(component)) continue;
        const name = @tagName(component);
        @field(whole, name) = @field(above, name) orelse @field(below, name);
    }
    if (below.game != null and above.game != null) whole.game = try GameComponents.merge(below.game.?, above.game.?);
    return whole;
}

/// What `resolveInstances` does with an instance whose prefab cannot be had — or includes itself
/// (`error.PrefabCycle`), or nests deeper than `OverrideEntry.max_depth` (`error.PrefabTooDeep`).
pub const MissingPrefab = enum {
    /// Fail with the prefab's error: a scene loaded to be played is whole or not at all.
    fail,
    /// Keep the instance as its own components, with nothing under it: a scene being edited is drawn
    /// whatever else is wrong.
    keep_own,
};

/// Where an entity a prefab gave values to came from, in the file resolved.
pub const Origin = struct {
    /// The instance it belongs to: an entity of the file.
    instance: EntityUuid,
    /// The prefab entities from the instance's prefab down to it; empty for the instance itself.
    path: OverrideEntry.Path,
    /// What its prefabs give it, before the file's own components and overrides: for an instance, its
    /// prefab's root; for an entity under one, everything the prefabs on its path made of it.
    inherited: Entity = .{},
    /// The file's override entry for it, if it has one; an instance's own are on the instance.
    entry: ?EntityUuid = null,
};

/// What a resolution found besides the scene: where each entity a prefab gave values to came from,
/// and the override entries that name no entity, skipped. What a tool needs to tell a prefab's values
/// from a file's own; a game passes none.
pub const Resolution = struct {
    origins: std.AutoArrayHashMapUnmanaged(EntityUuid, Origin) = .empty,
    stale: std.ArrayList(StaleEntry) = .empty,

    /// An override entry that names no entity, and which file holds it: the scene resolved (`null`),
    /// or a prefab nested in it.
    pub const StaleEntry = struct { prefab: ?asset.PrefabHandle, entry: EntityUuid };

    pub fn deinit(self: *Resolution, allocator: std.mem.Allocator) void {
        self.origins.deinit(allocator);
        self.stale.deinit(allocator);
    }

    pub fn clearRetainingCapacity(self: *Resolution) void {
        self.origins.clearRetainingCapacity();
        self.stale.clearRetainingCapacity();
    }
};

/// Every entity of `from` into `into`, which is emptied first and keeps its memory: each instance made
/// whole from its prefab's root, with an entity under it for each prefab entity below the root — nested
/// instances in turn — and then `from`'s override entries applied, which are not put themselves. So a
/// file's override beats a prefab's, which beats the one it nests. The prefabs come through `prefabs`,
/// so each is loaded once however many instances name it, and however often this runs. `resolution`,
/// if given, is filled with where each entity came from and the entries that fit nothing.
pub fn resolveInstances(into: *Scene2D, from: *const Scene2D, prefabs: *Prefabs, missing: MissingPrefab, resolution: ?*Resolution) ResolveError!void {
    into.clearRetainingCapacity();
    into.settings = from.settings;
    if (resolution) |found| found.clearRetainingCapacity();
    var expansion: Expansion = .{ .into = into, .prefabs = prefabs, .missing = missing, .resolution = resolution };
    for (from.uuids()) |uuid| {
        const entity = from.entity(uuid).?;
        if (from.isOverrideEntry(uuid)) continue;
        try expansion.place(uuid, entity, .{ .instance = uuid, .path = .{} });
    }
    // What the prefabs give, before the file's own overrides.
    if (resolution) |found| for (found.origins.keys(), found.origins.values()) |uuid, *origin| {
        if (origin.path.len > 0) origin.inherited = into.entity(uuid).?;
    };
    try expansion.applyOverrides(from, null, null);
}

/// One resolution's walk: the prefabs being expanded, outermost first, so one that includes itself is
/// found.
const Expansion = struct {
    into: *Scene2D,
    prefabs: *Prefabs,
    missing: MissingPrefab,
    resolution: ?*Resolution,
    expanding: utils.BoundedArray(asset.PrefabHandle, OverrideEntry.max_depth) = .{},

    /// Put `entity` under `uuid` — made whole if it is an instance, with its prefab's entities placed
    /// under it — `source` saying where in the file resolved it came from.
    fn place(self: *Expansion, uuid: EntityUuid, entity: Entity, source: Origin) ResolveError!void {
        const handle = entity.prefab orelse {
            try self.into.put(uuid, entity);
            try self.record(uuid, source, entity);
            return;
        };
        const prefab = self.findPrefab(handle) catch |err| switch (self.missing) {
            .fail => return err,
            .keep_own => {
                if (err == error.OutOfMemory) return err;
                try self.into.put(uuid, entity);
                try self.record(uuid, source, entity);
                return;
            },
        };
        try self.into.put(uuid, try resolve(prefab.rootEntity(), entity));
        try self.record(uuid, source, prefab.rootEntity());
        // Room is `findPrefab`'s to have checked.
        self.expanding.append(handle) catch unreachable;
        defer self.expanding.len -= 1;
        for (prefab.file.uuids()) |key| {
            if (key.eql(prefab.root) or prefab.file.isOverrideEntry(key)) continue;
            var below = prefab.file.entity(key).?;
            below.tag = null;
            const above = below.parent.?;
            below.parent = if (above.eql(prefab.root)) uuid else deriveInstanceEntity(uuid, makePrefabEntity(handle, above));
            var path = source.path;
            // As long as `expanding`, which `findPrefab` has kept within a path's room.
            path.append(key.as(PrefabEntityUuid)) catch unreachable;
            try self.place(deriveInstanceEntity(uuid, makePrefabEntity(handle, key)), below, .{ .instance = source.instance, .path = path });
        }
        try self.applyOverrides(&prefab.file, uuid, handle);
    }

    /// The prefab `handle`, refusing one already being expanded — it would include itself — or one
    /// nested past the deepest a path holds.
    fn findPrefab(self: *Expansion, handle: asset.PrefabHandle) !*const Prefab {
        for (self.expanding.constSlice()) |outer| if (outer.eql(handle)) return error.PrefabCycle;
        if (self.expanding.len == OverrideEntry.max_depth) return error.PrefabTooDeep;
        return self.prefabs.get(handle);
    }

    /// `file`'s override entries applied over what is placed: the scene's own (`instance` null), or a
    /// prefab's, placed as the instance `instance` of `prefab`, whose entries name its nested instances.
    fn applyOverrides(self: *Expansion, file: *const Scene2D, instance: ?EntityUuid, prefab: ?asset.PrefabHandle) !void {
        var entries = file.constQuery(&.{.override_entry});
        while (entries.next()) |entry| {
            const named = entry.override_entry.*;
            const owner = if (instance) |placed| deriveInstanceEntity(placed, makePrefabEntity(prefab.?, named.instance)) else named.instance;
            const target = deriveNestedInstanceEntity(owner, named.path.constSlice());
            const current = self.into.entity(target) orelse {
                if (self.resolution) |found| try found.stale.append(self.into.allocator, .{ .prefab = prefab, .entry = entry.uuid });
                continue;
            };
            self.into.replace(target, try override(current, file.entity(entry.uuid).?)) catch |err| switch (err) {
                // Found just above.
                error.EntityUnknown => unreachable,
                error.OutOfMemory => |e| return e,
            };
            if (instance == null) if (self.resolution) |found| if (found.origins.getPtr(target)) |origin| {
                origin.entry = entry.uuid;
            };
        }
    }

    /// The entity `prefab`'s file keys as `key`, as a prefab entity.
    fn makePrefabEntity(prefab: asset.PrefabHandle, key: EntityUuid) asset.PrefabEntity {
        return .{ .prefab = prefab, .uuid = key.as(PrefabEntityUuid) };
    }

    /// Where `uuid` came from, for an entity a prefab gave values to: an instance, or an entity under
    /// one. `inherited` is an instance's prefab root; for an entity under one it is filled in once every
    /// prefab has been applied (`resolveInstances`).
    fn record(self: *Expansion, uuid: EntityUuid, source: Origin, inherited: Entity) !void {
        const found = self.resolution orelse return;
        if (source.path.len == 0 and !self.into.has(uuid, .prefab)) return;
        var origin = source;
        origin.inherited = inherited;
        try found.origins.put(self.into.allocator, uuid, origin);
    }
};

/// Whether `outer` is `inner` or includes it, at any depth: what placing an instance of `inner` among
/// `outer`'s entities would make a prefab that includes itself. A prefab that cannot be had includes
/// nothing.
pub fn includesPrefab(prefabs: *Prefabs, outer: asset.PrefabHandle, inner: asset.PrefabHandle) std.mem.Allocator.Error!bool {
    return includesWithin(prefabs, outer, inner, OverrideEntry.max_depth);
}

fn includesWithin(prefabs: *Prefabs, outer: asset.PrefabHandle, inner: asset.PrefabHandle, depth: usize) std.mem.Allocator.Error!bool {
    if (outer.eql(inner)) return true;
    if (depth == 0) return false;
    const prefab = prefabs.get(outer) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => return false,
    };
    var nested = prefab.file.constQuery(&.{.prefab});
    while (nested.next()) |entity| {
        if (try includesWithin(prefabs, entity.prefab.*, inner, depth - 1)) return true;
    }
    return false;
}

/// The instances of `prefab` in `of`, by uuid: how a game finds every coin without naming each. In a
/// resolved scene, the instances nested in other prefabs' instances too.
pub fn findInstances(of: *const Scene2D, prefab: asset.PrefabHandle) Instances {
    return .{ .walk = of.constQuery(&.{.prefab}), .prefab = prefab };
}

/// The uuids of one prefab's instances, in uuid order.
pub const Instances = struct {
    walk: Scene2D.ConstQuery(&.{.prefab}),
    prefab: asset.PrefabHandle,

    pub fn next(self: *Instances) ?asset.EntityUuid {
        while (self.walk.next()) |entity| {
            if (entity.prefab.eql(self.prefab)) return entity.uuid;
        }
        return null;
    }

    /// How many instances are left to walk: all of them, on a fresh walk.
    pub fn count(self: Instances) usize {
        var rest = self;
        var counted: usize = 0;
        while (rest.next()) |_| counted += 1;
        return counted;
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
    const whole = try resolve(prefab, instance);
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

/// A prefab file's bytes, from a scene of prefab entities written as a tool writes one.
fn saveTestFile(file: *const Scene2D) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    errdefer out.deinit();
    try file.save(&out.writer, null);
    return out.toOwnedSlice();
}

fn expectRefused(expected: anyerror, file: *const Scene2D) !void {
    const bytes = try saveTestFile(file);
    defer std.testing.allocator.free(bytes);
    try std.testing.expectError(expected, parsePrefab(std.testing.allocator, bytes, null));
}

test "a prefab file is one tree of named entities under a root with no tag, place or prefab" {
    var file: Scene2D = .init(std.testing.allocator);
    defer file.deinit();
    try file.put(testUuid(1), .{ .shape = .{} });
    try file.put(testUuid(2), .{ .tag = try .fromText("light"), .parent = testUuid(1), .light = .{} });
    try file.put(testUuid(3), .{ .tag = try .fromText("flame"), .parent = testUuid(2) });
    {
        const bytes = try saveTestFile(&file);
        defer std.testing.allocator.free(bytes);
        var prefab = try parsePrefab(std.testing.allocator, bytes, null);
        defer prefab.deinit();
        try std.testing.expect(prefab.root.eql(testUuid(1)));
        try std.testing.expect(prefab.rootEntity().shape != null);
        try std.testing.expectEqual(3, prefab.file.count());
    }
    // Each rule broken alone, on a copy of the good file.
    const Case = struct { expected: anyerror, uuid: u8, entity: Entity };
    const cases = [_]Case{
        .{ .expected = error.PrefabRootRepeated, .uuid = 4, .entity = .{ .tag = try .fromText("loose") } },
        .{ .expected = error.PrefabRootTagged, .uuid = 1, .entity = .{ .tag = try .fromText("lamp"), .shape = .{} } },
        .{ .expected = error.PrefabRootPlaced, .uuid = 1, .entity = .{ .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } } } },
        .{ .expected = error.PrefabVariant, .uuid = 1, .entity = .{ .prefab = testPrefab(9) } },
        .{ .expected = error.PrefabEntityUntagged, .uuid = 3, .entity = .{ .parent = testUuid(2) } },
        .{ .expected = error.PrefabEntityNameShared, .uuid = 3, .entity = .{ .tag = try .fromText("light"), .parent = testUuid(2) } },
        .{ .expected = error.ParentUnknown, .uuid = 3, .entity = .{ .tag = try .fromText("flame"), .parent = testUuid(8) } },
        .{ .expected = error.OverrideWithStructure, .uuid = 5, .entity = .{ .tag = try .fromText("entry"), .override_entry = .{ .instance = testUuid(2), .path = try .fromSlice(&.{testUuid(3).as(PrefabEntityUuid)}) } } },
        .{ .expected = error.OverridePathEmpty, .uuid = 5, .entity = .{ .override_entry = .{ .instance = testUuid(2), .path = .{} } } },
    };
    for (cases) |case| {
        var broken: Scene2D = .init(std.testing.allocator);
        defer broken.deinit();
        for (file.uuids()) |uuid| try broken.put(uuid, file.entity(uuid).?);
        if (broken.contains(testUuid(case.uuid))) try broken.replace(testUuid(case.uuid), case.entity) else try broken.put(testUuid(case.uuid), case.entity);
        try expectRefused(case.expected, &broken);
    }
    // Two entities each other's parent: they never reach the root.
    var looped: Scene2D = .init(std.testing.allocator);
    defer looped.deinit();
    try looped.put(testUuid(1), .{});
    try looped.put(testUuid(2), .{ .tag = try .fromText("a"), .parent = testUuid(3) });
    try looped.put(testUuid(3), .{ .tag = try .fromText("b"), .parent = testUuid(2) });
    try expectRefused(error.ParentCycle, &looped);
    var empty: Scene2D = .init(std.testing.allocator);
    defer empty.deinit();
    try expectRefused(error.PrefabWithoutRoot, &empty);
    // A prefab is entities, not a scene: settings of its own are refused.
    var set: Scene2D = .init(std.testing.allocator);
    defer set.deinit();
    try set.put(testUuid(1), .{});
    set.settings.gravity = .{ .x = 0, .y = -1 };
    try expectRefused(error.PrefabWithSettings, &set);
}

test "the instances of one prefab are found, and only those" {
    var authored: Scene2D = .init(std.testing.allocator);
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

/// An `Assets` serving prefab files by handle, counting every load asked of it and what is held;
/// every other prefab fails to load. Nothing else is asked of it.
const TestLibrary = struct {
    files: std.AutoArrayHashMapUnmanaged(asset.PrefabHandle, []u8) = .empty,
    loads: u32 = 0,
    held: u32 = 0,

    fn deinit(self: *TestLibrary) void {
        for (self.files.values()) |bytes| std.testing.allocator.free(bytes);
        self.files.deinit(std.testing.allocator);
    }

    fn add(self: *TestLibrary, handle: asset.PrefabHandle, file: *const Scene2D) !void {
        const bytes = try saveTestFile(file);
        errdefer std.testing.allocator.free(bytes);
        try self.files.put(std.testing.allocator, handle, bytes);
    }

    fn assets(self: *TestLibrary) core.Assets {
        return .{ .ctx = self, .vtab = &vtab };
    }

    const vtab: core.Assets.VTab = blk: {
        var table: core.Assets.VTab = undefined;
        table.loadPrefab = &loadPrefab;
        table.wait = &wait;
        table.prefabBytes = &prefabBytes;
        table.unload = &unload;
        break :blk table;
    };

    fn from(ctx: *anyopaque) *TestLibrary {
        return @ptrCast(@alignCast(ctx));
    }
    fn loadPrefab(ctx: *anyopaque, handle: asset.PrefabHandle) core.Assets.Error!void {
        from(ctx).loads += 1;
        if (!from(ctx).files.contains(handle)) return error.AssetNotFound;
        from(ctx).held += 1;
    }
    /// A file is served whole by its load.
    fn wait(_: *anyopaque, _: asset.Handle) core.Assets.Error!void {}
    fn prefabBytes(ctx: *anyopaque, handle: asset.PrefabHandle) ?[]const u8 {
        return if (from(ctx).held > 0) from(ctx).files.get(handle) else null;
    }
    fn unload(ctx: *anyopaque, handle: asset.Handle) void {
        if (handle == .prefab and from(ctx).files.contains(handle.prefab)) from(ctx).held -= 1;
    }
};

/// The coin: a root with a map, and nothing under it.
fn addCoin(library: *TestLibrary) !asset.PrefabHandle {
    var file: Scene2D = .init(std.testing.allocator);
    defer file.deinit();
    try file.put(testUuid(0xc1), .{ .tilemap = .{ .map = .fromInt(0x00000000_0000_4000_8000_0000000000a1) } });
    try library.add(testPrefab(1), &file);
    return testPrefab(1);
}

test "each prefab is loaded once however many instances name it, and unloaded after" {
    var library: TestLibrary = .{};
    defer library.deinit();
    const coin = try addCoin(&library);
    var prefabs: Prefabs = .init(std.testing.allocator, library.assets());
    defer prefabs.deinit();
    var authored: Scene2D = .init(std.testing.allocator);
    defer authored.deinit();
    try authored.put(testUuid(1), .{ .prefab = coin });
    try authored.put(testUuid(2), .{ .prefab = coin, .tilemap = .{ .map = .fromInt(0x00000000_0000_4000_8000_0000000000b2) } });
    try authored.put(testUuid(3), .{});
    var whole: Scene2D = .init(std.testing.allocator);
    defer whole.deinit();

    try resolveInstances(&whole, &authored, &prefabs, .fail, null);
    try resolveInstances(&whole, &authored, &prefabs, .fail, null);
    try std.testing.expectEqual(@as(u32, 1), library.loads);
    try std.testing.expectEqual(@as(u32, 0), library.held);
    try std.testing.expectEqual(@as(usize, 3), whole.count());
    try std.testing.expect(whole.entity(testUuid(1)).?.tilemap.?.map.eql(.fromInt(0x00000000_0000_4000_8000_0000000000a1)));
    try std.testing.expect(whole.entity(testUuid(2)).?.tilemap.?.map.eql(.fromInt(0x00000000_0000_4000_8000_0000000000b2)));
    try std.testing.expect(whole.entity(testUuid(3)).?.tilemap == null);

    // Forgotten — its file changed — it is loaded again at the next ask, and only then.
    prefabs.forget(coin);
    try resolveInstances(&whole, &authored, &prefabs, .fail, null);
    try resolveInstances(&whole, &authored, &prefabs, .fail, null);
    try std.testing.expectEqual(@as(u32, 2), library.loads);
}

test "a prefab that cannot be had fails the resolution, or leaves the instance its own" {
    // A prefab the assets lack is logged as it is asked for.
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    var library: TestLibrary = .{};
    defer library.deinit();
    const coin = try addCoin(&library);
    var prefabs: Prefabs = .init(std.testing.allocator, library.assets());
    defer prefabs.deinit();
    var authored: Scene2D = .init(std.testing.allocator);
    defer authored.deinit();
    try authored.put(testUuid(1), .{ .prefab = testPrefab(2), .transform = .{ .position = .{ .x = 1, .y = 2, .z = 0 } } });
    try authored.put(testUuid(2), .{ .prefab = coin });
    var whole: Scene2D = .init(std.testing.allocator);
    defer whole.deinit();

    try std.testing.expectError(error.AssetNotFound, resolveInstances(&whole, &authored, &prefabs, .fail, null));
    // Asked again, the same error, and the file is not asked for again.
    try std.testing.expectError(error.AssetNotFound, prefabs.get(testPrefab(2)));
    try std.testing.expectEqual(@as(u32, 1), library.loads);

    try resolveInstances(&whole, &authored, &prefabs, .keep_own, null);
    try std.testing.expectEqual(@as(usize, 2), whole.count());
    const kept = whole.entity(testUuid(1)).?;
    try std.testing.expectEqual(@as(f32, 1), kept.transform.?.position.x);
    try std.testing.expect(kept.tilemap == null);
    try std.testing.expect(kept.prefab.?.eql(testPrefab(2)));
    try std.testing.expect(whole.entity(testUuid(2)).?.tilemap != null);
}

test "running out of memory while loading a prefab is not kept as the prefab's answer" {
    var library: TestLibrary = .{};
    defer library.deinit();
    const coin = try addCoin(&library);
    // The first allocation is the cache's entry; the second, the prefab's, fails.
    var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{ .fail_index = 1 });
    var prefabs: Prefabs = .init(failing.allocator(), library.assets());
    defer prefabs.deinit();

    try std.testing.expectError(error.OutOfMemory, prefabs.get(coin));
    // Asked again with memory to spare, the prefab is loaded and had; a kept failure would answer
    // `OutOfMemory` again without reading the file.
    failing.fail_index = std.math.maxInt(usize);
    const had = try prefabs.get(coin);
    try std.testing.expect(had.rootEntity().tilemap != null);
    try std.testing.expectEqual(@as(u32, 2), library.loads);
}

/// The torch: a root with a shape, and a `flame` under it, a light of 2. The lamp: a root, a `light`
/// of 1 under it, and a `torch` under it that is the torch, placed, whose flame the lamp overrides to 5.
/// A prefab that includes itself. And a chain of five prefabs, each nesting the next.
const LampFixture = struct {
    const torch = testPrefab(2);
    const lamp = testPrefab(3);
    const loop = testPrefab(4);
    /// The outermost of the chain; `chain + 4` the innermost.
    const chain = 0x10;
    // Each as its file keys it, and as its prefab's entity, what the build would name.
    const flame_key = testUuid(0xf1);
    const light_key = testUuid(0xb1);
    const torch_key = testUuid(0xb2);
    const flame: asset.PrefabEntity = .{ .prefab = torch, .uuid = flame_key.as(PrefabEntityUuid) };
    const light: asset.PrefabEntity = .{ .prefab = lamp, .uuid = light_key.as(PrefabEntityUuid) };
    const torch_in_lamp: asset.PrefabEntity = .{ .prefab = lamp, .uuid = torch_key.as(PrefabEntityUuid) };

    fn fill(library: *TestLibrary) !void {
        var torch_file: Scene2D = .init(std.testing.allocator);
        defer torch_file.deinit();
        try torch_file.put(testUuid(0xf0), .{ .shape = .{} });
        try torch_file.put(flame_key, .{ .tag = try .fromText("flame"), .parent = testUuid(0xf0), .transform = .{ .position = .{ .x = 0, .y = 0.5, .z = 0 } }, .light = .{ .intensity = 2 } });
        try library.add(torch, &torch_file);

        var lamp_file: Scene2D = .init(std.testing.allocator);
        defer lamp_file.deinit();
        try lamp_file.put(testUuid(0xb0), .{});
        try lamp_file.put(light_key, .{ .tag = try .fromText("light"), .parent = testUuid(0xb0), .transform = .{ .position = .{ .x = 0, .y = 1, .z = 0 } }, .light = .{ .intensity = 1 } });
        try lamp_file.put(torch_key, .{ .tag = try .fromText("torch"), .parent = testUuid(0xb0), .transform = .{ .position = .{ .x = 1, .y = 0, .z = 0 } }, .prefab = torch });
        try lamp_file.put(testUuid(0xb3), .{ .override_entry = .{ .instance = torch_key, .path = try .fromSlice(&.{flame.uuid}) }, .light = .{ .intensity = 5 } });
        try library.add(lamp, &lamp_file);

        var loop_file: Scene2D = .init(std.testing.allocator);
        defer loop_file.deinit();
        try loop_file.put(testUuid(0xd0), .{});
        try loop_file.put(testUuid(0xd1), .{ .tag = try .fromText("again"), .parent = testUuid(0xd0), .prefab = loop });
        try library.add(loop, &loop_file);

        for (0..5) |link| {
            var link_file: Scene2D = .init(std.testing.allocator);
            defer link_file.deinit();
            try link_file.put(testUuid(0xe0), .{});
            if (link < 4) try link_file.put(testUuid(0xe1), .{ .tag = try .fromText("next"), .parent = testUuid(0xe0), .prefab = testPrefab(chain + @as(u8, @intCast(link)) + 1) });
            try library.add(testPrefab(chain + @as(u8, @intCast(link))), &link_file);
        }
    }
};

test "an instance's entities are its prefab's entities under it, nested prefabs too, each under a uuid of its own" {
    var library: TestLibrary = .{};
    defer library.deinit();
    try LampFixture.fill(&library);
    var prefabs: Prefabs = .init(std.testing.allocator, library.assets());
    defer prefabs.deinit();
    var authored: Scene2D = .init(std.testing.allocator);
    defer authored.deinit();
    const a = testUuid(1);
    const b = testUuid(2);
    try authored.put(a, .{ .tag = try .fromText("lamp_1"), .transform = .{ .position = .{ .x = 10, .y = 0, .z = 0 } }, .prefab = LampFixture.lamp });
    try authored.put(b, .{ .tag = try .fromText("lamp_2"), .transform = .{ .position = .{ .x = 20, .y = 0, .z = 0 } }, .prefab = LampFixture.lamp });
    var whole: Scene2D = .init(std.testing.allocator);
    defer whole.deinit();
    try resolveInstances(&whole, &authored, &prefabs, .fail, null);

    // Two instances, each with its light, its torch and the torch's flame.
    try std.testing.expectEqual(8, whole.count());
    const a_light = deriveInstanceEntity(a, LampFixture.light);
    const a_torch = deriveInstanceEntity(a, LampFixture.torch_in_lamp);
    const a_flame = deriveInstanceEntity(a_torch, LampFixture.flame);
    try std.testing.expect(whole.get(a_light, .parent).?.eql(a));
    try std.testing.expect(whole.get(a_torch, .parent).?.eql(a));
    try std.testing.expect(whole.get(a_flame, .parent).?.eql(a_torch));
    // No tag of their own: a prefab entity's name repeats in every instance.
    try std.testing.expect(!whole.has(a_light, .tag));
    // The nested torch is the torch: its root's shape, still naming its prefab.
    try std.testing.expect(whole.has(a_torch, .shape));
    try std.testing.expect(whole.get(a_torch, .prefab).?.eql(LampFixture.torch));
    // The lamp's override of its torch's flame beats the torch's own light.
    try std.testing.expectEqual(@as(f32, 5), whole.get(a_flame, .light).?.intensity);
    try std.testing.expectEqual(@as(f32, 1), whole.get(a_light, .light).?.intensity);
    // Found checked: through the instance of the prefab that has them, nested ones through theirs.
    try std.testing.expect((try findInstanceEntity(&whole, a, LampFixture.light)).eql(a_light));
    try std.testing.expect((try findInstanceEntity(&whole, a_torch, LampFixture.flame)).eql(a_flame));
    // A torch is not a lamp, an entity of no instance is not one either, and nothing is not there.
    try std.testing.expectError(error.InstanceOfAnotherPrefab, findInstanceEntity(&whole, a_torch, LampFixture.light));
    try std.testing.expectError(error.InstanceOfAnotherPrefab, findInstanceEntity(&whole, a_light, LampFixture.light));
    try std.testing.expectError(error.EntityUnknown, findInstanceEntity(&whole, testUuid(9), LampFixture.light));
    // A lamp whose prefab has no entity by that uuid, whatever names were generated.
    try std.testing.expectError(error.EntityUnknown, findInstanceEntity(&whole, a, .{ .prefab = LampFixture.lamp, .uuid = testUuid(0xee).as(PrefabEntityUuid) }));
    // The other instance's are others, and the same on every resolution.
    const b_light = deriveInstanceEntity(b, LampFixture.light);
    try std.testing.expect(!b_light.eql(a_light));
    try std.testing.expect(whole.contains(b_light));
    var again: Scene2D = .init(std.testing.allocator);
    defer again.deinit();
    try resolveInstances(&again, &authored, &prefabs, .fail, null);
    for (whole.uuids(), again.uuids()) |first, second| try std.testing.expect(first.eql(second));
    // A tree a game can place.
    var placed = try @import("../scene/hierarchy.zig").Hierarchy(Scene2D).build(std.testing.allocator, &whole, .fail);
    defer placed.deinit();
    try std.testing.expectEqual(@as(f32, 11), placed.world(a_torch).position.x);
}

test "a file's override beats its prefab's, and one that fits nothing is skipped and reported" {
    var library: TestLibrary = .{};
    defer library.deinit();
    try LampFixture.fill(&library);
    var prefabs: Prefabs = .init(std.testing.allocator, library.assets());
    defer prefabs.deinit();
    var authored: Scene2D = .init(std.testing.allocator);
    defer authored.deinit();
    const a = testUuid(1);
    try authored.put(a, .{ .tag = try .fromText("lamp_1"), .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } }, .prefab = LampFixture.lamp });
    // The scene's: the lamp's light, and the flame of the lamp's torch, over the lamp's own override.
    try authored.put(testUuid(5), .{ .override_entry = .{ .instance = a, .path = try .fromSlice(&.{LampFixture.light.uuid}) }, .light = .{ .intensity = 9 } });
    try authored.put(testUuid(6), .{ .override_entry = .{ .instance = a, .path = try .fromSlice(&.{ LampFixture.torch_in_lamp.uuid, LampFixture.flame.uuid }) }, .light = .{ .intensity = 7 } });
    // An entity the lamp does not have.
    try authored.put(testUuid(7), .{ .override_entry = .{ .instance = a, .path = try .fromSlice(&.{testUuid(0xee).as(PrefabEntityUuid)}) }, .light = .{} });
    var whole: Scene2D = .init(std.testing.allocator);
    defer whole.deinit();
    var resolution: Resolution = .{};
    defer resolution.deinit(std.testing.allocator);
    try resolveInstances(&whole, &authored, &prefabs, .fail, &resolution);

    const light = deriveInstanceEntity(a, LampFixture.light);
    const flame = deriveInstanceEntity(deriveInstanceEntity(a, LampFixture.torch_in_lamp), LampFixture.flame);
    try std.testing.expectEqual(@as(f32, 9), whole.get(light, .light).?.intensity);
    try std.testing.expectEqual(@as(f32, 7), whole.get(flame, .light).?.intensity);
    // Entries are not entities.
    try std.testing.expect(!whole.contains(testUuid(5)));
    // Where each came from: the instance, the path, what the prefabs gave and the entry.
    const origin = resolution.origins.get(flame).?;
    try std.testing.expect(origin.instance.eql(a));
    try std.testing.expectEqual(2, origin.path.len);
    try std.testing.expectEqual(@as(f32, 5), origin.inherited.light.?.intensity);
    try std.testing.expect(origin.entry.?.eql(testUuid(6)));
    try std.testing.expect(resolution.origins.get(a).?.inherited.light == null);
    try std.testing.expectEqual(1, resolution.stale.items.len);
    try std.testing.expect(resolution.stale.items[0].entry.eql(testUuid(7)));
}

test "an instance copied with its override entries has its copy's entities overridden alike" {
    var library: TestLibrary = .{};
    defer library.deinit();
    try LampFixture.fill(&library);
    var prefabs: Prefabs = .init(std.testing.allocator, library.assets());
    defer prefabs.deinit();
    var authored: Scene2D = .init(std.testing.allocator);
    defer authored.deinit();
    const a = testUuid(1);
    try authored.put(a, .{ .tag = try .fromText("lamp_1"), .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } }, .prefab = LampFixture.lamp });
    try authored.put(testUuid(5), .{ .override_entry = .{ .instance = a, .path = try .fromSlice(&.{LampFixture.light.uuid}) }, .light = .{ .intensity = 9 } });
    var whole: Scene2D = .init(std.testing.allocator);
    defer whole.deinit();

    var fragment: Scene2D = .init(std.testing.allocator);
    defer fragment.deinit();
    for (authored.uuids()) |uuid| try fragment.put(uuid, authored.entity(uuid).?);
    var prng: std.Random.DefaultPrng = .init(3);
    const copies = try authored.insertCopies(prng.random(), &fragment);
    defer std.testing.allocator.free(copies);
    try std.testing.expectEqual(2, countInstances(&authored, LampFixture.lamp));
    try resolveInstances(&whole, &authored, &prefabs, .fail, null);
    var instances = findInstances(&authored, LampFixture.lamp);
    while (instances.next()) |instance| {
        try std.testing.expectEqual(@as(f32, 9), whole.get(deriveInstanceEntity(instance, LampFixture.light), .light).?.intensity);
    }
}

test "a prefab that includes itself, or nests too deep, is refused, or its instance kept as its own" {
    var library: TestLibrary = .{};
    defer library.deinit();
    try LampFixture.fill(&library);
    var prefabs: Prefabs = .init(std.testing.allocator, library.assets());
    defer prefabs.deinit();
    var authored: Scene2D = .init(std.testing.allocator);
    defer authored.deinit();
    try authored.put(testUuid(1), .{ .prefab = LampFixture.loop });
    var whole: Scene2D = .init(std.testing.allocator);
    defer whole.deinit();
    try std.testing.expectError(error.PrefabCycle, resolveInstances(&whole, &authored, &prefabs, .fail, null));
    try resolveInstances(&whole, &authored, &prefabs, .keep_own, null);
    // The instance, its prefab's one entity, and that one kept as its own: nothing more.
    try std.testing.expectEqual(2, whole.count());

    // Five prefabs, each nesting the next: one deeper than a path holds.
    var deep: Scene2D = .init(std.testing.allocator);
    defer deep.deinit();
    try deep.put(testUuid(1), .{ .prefab = testPrefab(LampFixture.chain) });
    try std.testing.expectError(error.PrefabTooDeep, resolveInstances(&whole, &deep, &prefabs, .fail, null));
    // Four are as deep as it goes.
    var four: Scene2D = .init(std.testing.allocator);
    defer four.deinit();
    try four.put(testUuid(1), .{ .prefab = testPrefab(LampFixture.chain + 1) });
    try resolveInstances(&whole, &four, &prefabs, .fail, null);
    try std.testing.expectEqual(4, whole.count());
}

test "a prefab includes itself and what it nests, at any depth, and nothing it cannot have" {
    // A prefab the assets lack is logged as it is asked for.
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    var library: TestLibrary = .{};
    defer library.deinit();
    try LampFixture.fill(&library);
    var prefabs: Prefabs = .init(std.testing.allocator, library.assets());
    defer prefabs.deinit();
    try std.testing.expect(try includesPrefab(&prefabs, LampFixture.lamp, LampFixture.lamp));
    try std.testing.expect(try includesPrefab(&prefabs, LampFixture.lamp, LampFixture.torch));
    try std.testing.expect(!try includesPrefab(&prefabs, LampFixture.torch, LampFixture.lamp));
    // Four links down, as deep as a path goes, and three.
    try std.testing.expect(try includesPrefab(&prefabs, testPrefab(LampFixture.chain), testPrefab(LampFixture.chain + 4)));
    try std.testing.expect(try includesPrefab(&prefabs, testPrefab(LampFixture.chain + 1), testPrefab(LampFixture.chain + 4)));
    // A prefab that cannot be had nests nothing.
    try std.testing.expect(!try includesPrefab(&prefabs, testPrefab(0x7f), LampFixture.torch));
}

fn countInstances(of: *const Scene2D, prefab: asset.PrefabHandle) usize {
    var count: usize = 0;
    var instances = findInstances(of, prefab);
    while (instances.next()) |_| count += 1;
    return count;
}

test "an instance's game components replace its prefab's one at a time, and too many together are refused" {
    var prefab: Entity = .{ .game = .{} };
    try prefab.game.?.put("node", "{\"kind\":\"tree\",\"charges\":3}");
    try prefab.game.?.put("health", "{\"current\":10}");
    var instance: Entity = .{ .prefab = testPrefab(1), .game = .{} };
    try instance.game.?.put("node", "{\"kind\":\"rock\",\"charges\":1}");
    const whole = try resolve(prefab, instance);
    try std.testing.expectEqualStrings("{\"kind\":\"rock\",\"charges\":1}", whole.game.?.find("node").?);
    try std.testing.expectEqualStrings("{\"current\":10}", whole.game.?.find("health").?);
    // An instance with none takes its prefab's whole.
    const plain = try resolve(prefab, .{ .prefab = testPrefab(1) });
    try std.testing.expect(storage.eql(GameComponents, prefab.game.?, plain.game.?));

    var big: [GameComponents.capacity / 2]u8 = @splat('1');
    var full: Entity = .{ .game = .{} };
    try full.game.?.put("a", &big);
    var more: Entity = .{ .prefab = testPrefab(1), .game = .{} };
    try more.game.?.put("b", &big);
    try std.testing.expectError(error.CapacityExceeded, resolve(full, more));
}

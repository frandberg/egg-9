//! What a 2D document has that no other kind's does, and the steps only it takes: prefab instances —
//! the scene as drawn with each made whole, the prefabs parsed, where each entity's values came from — the
//! prefab documents a 2D scene may open, the tilemaps painted and the brush's stroke, and the animators
//! edited. `Document(.scene2d)` holds one (`parts`) and asks it at fixed points; each step takes what it
//! works on — the scene, the history — and nothing else of the document's (`editor/CLAUDE.md`, the
//! document).

const std = @import("std");
const engine = @import("egg-9");
const utils = @import("utils");
const instances = @import("instances.zig");
const parenting = @import("parenting.zig");
const fitting = @import("fitting.zig");
const document_file = @import("document.zig");
const history_file = @import("history.zig");
const TileEdits = @import("TileEdits.zig");
const AnimatorEdits = @import("AnimatorEdits.zig");
const Authoring = @import("Authoring.zig");
const Collections = @import("Collections.zig");
const RegistryIndex = @import("../assets/RegistryIndex.zig");
const Status = @import("../ui/Status.zig");

const math = engine.math;
const log = std.log.scoped(.editor);

const Parts2D = @This();
const Scene = engine.scene2d.Scene2D;
const Entity = Scene.Entity;
const Hierarchy = engine.scene.Hierarchy(Scene);
const History = history_file.History(Scene);
const EntityUuid = engine.asset.EntityUuid;
const PrefabEntityUuid = engine.asset.PrefabEntityUuid;
const TilemapHandle = engine.asset.TilemapHandle;

allocator: std.mem.Allocator,
io: std.Io,
/// Where each tilemap's, animator's and prefab's source is: the game's registry.
registry_index: *const RegistryIndex,
status: *Status,
/// What the document is: a scene, or the prefab it is the file of.
role: Role,
/// The scene as drawn: every instance made whole from its prefab (`engine.scene2d.resolveInstances`),
/// rebuilt by `refresh` once a frame, before any panel reads it. Never edited — an edit to it would be
/// lost at the next rebuild — and never saved.
resolved: Scene,
/// The prefabs the scene's instances name, parsed once each; one that cannot be had is logged once.
prefabs: engine.scene2d.Prefabs,
/// Where each entity of `resolved` a prefab gave values to came from — its instance, its path, what its
/// prefabs give it, its override entry — rebuilt with it: what `instances` overrides, reverts and applies
/// by.
resolution: engine.scene2d.Resolution = .{},
/// The override entries that name no entity, each warned of once.
warned_stale: std.AutoHashMapUnmanaged(EntityUuid, void) = .empty,
/// Each tilemap drawn, as read from its source and painted since — and served, as painted, to whatever is
/// handed `tile_edits.assets()`.
tile_edits: TileEdits,
/// Each animator a scene's sprites are drawn by, as read from its source and edited since — served, as
/// edited, under the tile edits (`tile_edits.assets()` passes it on). A scene's alone: a prefab's document
/// edits none, and is drawn through the scene's.
animator_edits: AnimatorEdits,
/// The brush stroke under way: the map's cells when it began, until the button comes up and it joins the
/// history as one step.
stroke: ?Stroke = null,

const Stroke = struct { map: TilemapHandle, before: []u16 };

/// What a 2D document is: a scene, or one prefab's file.
pub const Role = union(enum) {
    scene,
    /// One prefab's file: its root, with no tag, place or parent — what an instance's own components
    /// override — and the entities under it.
    prefab: engine.asset.PrefabHandle,
};

/// Where a pasted or duplicated entity lands relative to its original: right and down.
pub const copy_offset: math.Vec3f = .{ .x = 0.5, .y = -0.5, .z = 0 };

/// What rebuilding the view fails with: resolving the scene's instances — their prefabs loaded and
/// checked — and their placements; and out of memory.
pub const ViewError = engine.scene2d.ResolveError || engine.scene.storage.ReplaceError;

/// An asset an entity is made from: what is dropped from the Assets panel.
pub const Asset = union(enum) {
    sprite: engine.renderer2d.sprite.SpriteRef,
    texture: engine.asset.TextureHandle,
    tilemap: TilemapHandle,
    prefab: engine.asset.PrefabHandle,
    font: engine.asset.FontHandle,
};

/// What making a prefab's file of an entity fails with: its tree, an entity with nothing to make a prefab
/// of, and out of memory.
pub const PrefabFileError = Hierarchy.BuildError || engine.scene.storage.PutError || engine.scene.storage.ReplaceError || error{PrefabEmpty};
/// What replacing an entity with an instance fails with: its tree, and out of memory.
pub const TreeError = Hierarchy.BuildError || engine.scene.storage.ReplaceError;

/// In place, as the tile edits are served over the animator edits beside them. `assets` is what the
/// prefabs, the animators and the maps are served over: the runtime's.
pub fn init(self: *Parts2D, allocator: std.mem.Allocator, io: std.Io, assets: engine.Assets, registry_index: *const RegistryIndex, status: *Status, role: Role) void {
    self.* = .{
        .allocator = allocator,
        .io = io,
        .registry_index = registry_index,
        .status = status,
        .role = role,
        .resolved = .init(allocator),
        .prefabs = .init(allocator, assets),
        .tile_edits = undefined,
        .animator_edits = .init(allocator, assets),
    };
    self.tile_edits = .init(allocator, self.animator_edits.assets());
}

pub fn deinit(self: *Parts2D) void {
    if (self.stroke) |stroke| self.allocator.free(stroke.before);
    self.tile_edits.deinit();
    self.animator_edits.deinit();
    self.resolved.deinit();
    self.resolution.deinit(self.allocator);
    self.warned_stale.deinit(self.allocator);
    self.prefabs.deinit();
}

/// What is drawn, picked, outlined and listed: the scene with its instances made whole.
pub fn drawn(self: *const Parts2D, _: *const Scene) *const Scene {
    return &self.resolved;
}

/// `resolved` made from `scene`: every instance whole, the stale override entries warned of once, and a
/// prefab's entities placed at the origin.
pub fn refresh(self: *Parts2D, scene: *const Scene) ViewError!void {
    try engine.scene2d.resolveInstances(&self.resolved, scene, &self.prefabs, .keep_own, &self.resolution);
    for (self.resolution.stale.items) |stale| {
        if ((try self.warned_stale.fetchPut(self.allocator, stale.entry, {})) != null) continue;
        log.warn("override entry {f} names no entity of its instance — its prefab changed since; it is kept, and does nothing", .{stale.entry});
    }
    // A prefab has no place: it is drawn, framed and picked at the world's origin, which is never saved.
    if (self.role == .prefab) for (self.resolved.uuids()) |uuid| {
        if (!self.resolved.has(uuid, .transform)) try self.resolved.set(uuid, .transform, .{ .position = .{ .x = 0, .y = 0, .z = 0 } });
    };
}

/// What the document is called: a prefab's registry name, or its file's name.
pub fn findName(self: *const Parts2D, scene_path: []const u8) []const u8 {
    return switch (self.role) {
        .scene => std.fs.path.basename(scene_path),
        .prefab => |handle| if (RegistryIndex.find(RegistryIndex.Prefab, self.registry_index.prefabs, handle)) |entry| entry.name else std.fs.path.basename(scene_path),
    };
}

pub fn isPrefab(self: *const Parts2D) bool {
    return self.role == .prefab;
}

/// A prefab's root (`engine.scene2d.findPrefabRoot`). `null` in a scene, or in a prefab being edited into
/// another shape.
pub fn findPrefabRoot(self: *const Parts2D, scene: *const Scene) ?EntityUuid {
    if (self.role == .scene) return null;
    return engine.scene2d.findPrefabRoot(scene) catch null;
}

/// Whether `entity` is refused here, saying why in the status line: an instance of a prefab that would
/// include the prefab being edited.
pub fn refuseAdding(self: *Parts2D, entity: Entity) engine.scene.storage.PutError!bool {
    const prefab = entity.prefab orelse return false;
    const editing = switch (self.role) {
        .scene => return false,
        .prefab => |handle| handle,
    };
    if (!try engine.scene2d.includesPrefab(&self.prefabs, prefab, editing)) return false;
    self.status.set("cannot place it here: it would make a prefab that includes itself", .{});
    return true;
}

pub fn isInstance(_: *const Parts2D, scene: *const Scene, uuid: EntityUuid) bool {
    return scene.has(uuid, .prefab);
}

pub fn isInstanceEntity(self: *const Parts2D, scene: *const Scene, uuid: EntityUuid) bool {
    return instances.isInstanceEntity(scene, &self.resolution, uuid);
}

pub fn findOwn(self: *const Parts2D, scene: *const Scene, uuid: EntityUuid) ?EntityUuid {
    return instances.findOwn(scene, &self.resolution, uuid);
}

pub fn ensureOwn(self: *Parts2D, scene: *Scene, random: std.Random, uuid: EntityUuid) engine.scene.storage.PutError!EntityUuid {
    return instances.ensureOwn(scene, &self.resolution, random, uuid);
}

pub fn removeOwn(self: *Parts2D, scene: *Scene, uuid: EntityUuid, comptime component: Scene.Component) void {
    instances.removeOwn(scene, &self.resolution, uuid, component);
}

pub fn isFromPrefab(self: *const Parts2D, scene: *const Scene, uuid: EntityUuid, comptime component: Scene.Component) bool {
    return instances.isFromPrefab(scene, &self.resolution, uuid, component);
}

pub fn isOverride(self: *const Parts2D, scene: *const Scene, uuid: EntityUuid, comptime component: Scene.Component) bool {
    return instances.isOverride(scene, &self.resolution, uuid, component);
}

/// The override entries of every instance among `taken`, appended to `out`: what goes where an instance
/// goes.
pub fn appendEntriesOf(_: *const Parts2D, allocator: std.mem.Allocator, scene: *const Scene, taken: []const EntityUuid, out: *std.ArrayList(EntityUuid)) std.mem.Allocator.Error!void {
    try instances.appendEntriesOf(allocator, scene, taken, out);
}

/// What a click on `hit` selects, `selected` being the selection: an entity an instance made selects its
/// instance — the scene's outermost — unless that instance, or one of its entities, is selected already,
/// when it is the entity itself: a first click takes the whole, a second the part.
pub fn findPicked(self: *const Parts2D, scene: *const Scene, selected: []const EntityUuid, hit: EntityUuid) EntityUuid {
    const origin = self.resolution.origins.get(hit) orelse return hit;
    if (!instances.isInstanceEntity(scene, &self.resolution, hit)) return hit;
    for (selected) |uuid| {
        if (uuid.eql(origin.instance)) return hit;
        if (self.resolution.origins.get(uuid)) |other| if (other.instance.eql(origin.instance)) return hit;
    }
    return origin.instance;
}

/// `uuid`'s own transform, to move it by: an entity's own, or an instance's entity's override of its
/// transform — made from what its prefab gives the first time it is moved. `null` for an entity with none,
/// such as a prefab's root.
pub fn ensureOwnTransform(self: *Parts2D, scene: *Scene, random: std.Random, uuid: EntityUuid) (engine.scene.storage.AddError || engine.scene.storage.PutError)!?*math.Transform2D {
    if (instances.isInstanceEntity(scene, &self.resolution, uuid)) {
        if (instances.isFromPrefab(scene, &self.resolution, uuid, .transform)) {
            try instances.override(scene, &self.resolution, random, &.{uuid}, .transform);
        }
    }
    return scene.get(instances.findOwn(scene, &self.resolution, uuid) orelse return null, .transform);
}

/// What `uuid` is called when it has no tag of its own: for an entity an instance made, its prefab
/// entity's name in the prefab that has it; for a prefab's root, the prefab. `null` for any other.
pub fn findLabel(self: *Parts2D, scene: *const Scene, scene_path: []const u8, uuid: EntityUuid) ?[]const u8 {
    if (instances.isInstanceEntity(scene, &self.resolution, uuid)) {
        // The prefab that has it is where its own values would be applied (`findApplyTargets`).
        for (self.findApplyTargets(scene, uuid).constSlice()) |target| switch (target.place) {
            .entity => |entity| {
                const prefab = self.prefabs.get(target.prefab) catch return null;
                return if (prefab.file.constGet(entity.as(EntityUuid), .tag)) |tag| tag.text() else null;
            },
            .root, .entry => {},
        };
        return null;
    }
    if (self.findPrefabRoot(scene)) |root| if (root.eql(uuid)) return self.findName(scene_path);
    return null;
}

/// The entity `asset` makes, placed by `transform` — relative to `parent`, when it has one. A texture is a
/// sprite of the whole texture. A tilemap gets both its components, naming the one map: a map is usually
/// drawn and collided, and taking the collider off scenery is one click. A prefab makes an instance, its
/// place its own and everything else the prefab's until overridden; a font, words to edit.
pub fn makeEntity(asset: Asset, transform: math.Transform2D, parent: ?EntityUuid) Entity {
    var entity: Entity = .{ .transform = transform, .parent = parent };
    switch (asset) {
        .sprite => |ref| entity.sprite = .{ .source = .{ .atlas_sprite = ref } },
        .texture => |texture| entity.sprite = .{ .source = .{ .texture = texture } },
        .tilemap => |map| {
            entity.tilemap = .{ .map = map };
            entity.tilemap_collider = .{ .map = map };
        },
        .prefab => |prefab| entity.prefab = prefab,
        .font => |font| entity.text = .{
            .font = font,
            // Four bytes always fit a text's string.
            .string = @FieldType(engine.renderer2d.text.Text, "string").fromText("Text") catch unreachable,
        },
    }
    return entity;
}

/// Every fitted body refitted to the shape or sprite its entity draws (`fitting.refitBodies`).
pub fn refit(self: *const Parts2D, scene: *Scene, authoring: *Authoring, owned: *const engine.AssetSet) void {
    fitting.refitBodies(scene, &self.resolution, authoring, owned);
}

/// What the history diffs and writes back: the scene, its painted maps and its authoring, and a scene's
/// collections and animators — none for a prefab.
pub fn subject(self: *Parts2D, scene: *Scene, authoring: *Authoring, collections: *Collections) History.Subject {
    const is_scene = self.role == .scene;
    return .{
        .scene = scene,
        .tiles = &self.tile_edits,
        .authoring = authoring,
        .collections = if (is_scene) collections else null,
        .animators = if (is_scene) &self.animator_edits else null,
    };
}

/// A prefab document saved whole by a prefab's rules (`writePrefab`), with its authoring: whether it was
/// written, the reason in the status line when not; `null` for a scene, which every kind's save writes. A
/// root alone is a prefab, as File → New prefab makes one.
pub fn savePrefab(self: *Parts2D, scene: *const Scene, scene_path: []const u8, authoring: *const Authoring) std.mem.Allocator.Error!?bool {
    if (self.role != .prefab) return null;
    if (!try self.writePrefab(scene_path, scene)) return false;
    if (!try authoring.save(self.io, self.status, scene_path)) return false;
    self.status.set("saved {s}", .{self.findName(scene_path)});
    return true;
}

/// Nothing beyond what every kind's save refuses.
pub fn refuseSaving(_: *Parts2D, _: *const Scene) std.mem.Allocator.Error!bool {
    return false;
}

/// A scene's save finished after its file: every painted map and edited animator to its source, which the
/// next build turns into what the game ships, and the status saying what was written. Whether all of it
/// was.
pub fn finishSave(self: *Parts2D, entities: usize) std.mem.Allocator.Error!bool {
    const maps = (try self.tile_edits.saveModified(self.io, self.status)) orelse return false;
    const animators = (try self.animator_edits.saveModified(self.io, self.status)) orelse return false;
    self.status.set("saved {d} {s}, {d} {s} and {d} {s}", .{ entities, Status.pluralize(entities, "entity", "entities"), maps, Status.pluralize(maps, "tilemap", "tilemaps"), animators, Status.pluralize(animators, "animator", "animators") });
    return true;
}

/// After a revert: the painted maps and the edited animators read back from their sources, a revert being
/// of everything unsaved.
pub fn revert(self: *Parts2D, history: *History) std.mem.Allocator.Error!void {
    try self.endStroke(history);
    for (self.tile_edits.maps.keys()) |handle| try self.tile_edits.seedSource(self.io, self.registry_index, handle);
    for (self.animator_edits.animators.keys()) |handle| try self.animator_edits.seedSource(self.io, self.registry_index, handle);
}

/// Read each tilemap's source the first time the scene as drawn names it — a drawn tilemap's, or a
/// colliding one's, an instance's from its prefab included: what is shown, painted, played and saved is
/// then the committed file, whatever the last build made of it (`TileEdits.assets`).
pub fn seedTilemaps(self: *Parts2D) std.mem.Allocator.Error!void {
    inline for (.{ .tilemap, .tilemap_collider }) |component| {
        var maps = self.resolved.constQuery(&.{component});
        while (maps.next()) |item| {
            const map = @field(item, @tagName(component)).map;
            if (!self.tile_edits.isKnown(map)) try self.tile_edits.seedSource(self.io, self.registry_index, map);
        }
    }
}

/// Read each animator's source the first time a scene's sprite is drawn by it: what is shown, edited,
/// played and saved is then the committed file (`AnimatorEdits.assets`). Before a frame's history session
/// begins, so an edit to one is never the session that read it. A prefab's document edits none.
pub fn seedAnimators(self: *Parts2D) std.mem.Allocator.Error!void {
    if (self.role != .scene) return;
    var animated = self.resolved.constQuery(&.{.animation});
    while (animated.next()) |item| {
        if (!self.animator_edits.isKnown(item.animation.animator)) try self.animator_edits.seedSource(self.io, self.registry_index, item.animation.animator);
    }
}

/// A brush stroke on `map` begins: a press. Press to release is one undo step (`endStroke`).
pub fn beginStroke(self: *Parts2D, map: TilemapHandle) std.mem.Allocator.Error!void {
    if (self.stroke != null) return;
    const edited = self.tile_edits.get(map) orelse return;
    self.stroke = .{ .map = map, .before = try self.allocator.dupe(u16, edited.cells) };
}

/// Paint cell `(x, y)` of the stroke's map with `value` — 0 erases. Nothing without a stroke.
pub fn paint(self: *Parts2D, x: u32, y: u32, value: u16) void {
    const stroke = self.stroke orelse return;
    _ = self.tile_edits.paint(stroke.map, x, y, value);
}

/// The stroke under way is over: what it painted joins `history`'s open session as one change.
pub fn endStroke(self: *Parts2D, history: *History) std.mem.Allocator.Error!void {
    const stroke = self.stroke orelse return;
    self.stroke = null;
    defer self.allocator.free(stroke.before);
    const map = self.tile_edits.get(stroke.map) orelse return;
    if (std.mem.eql(u16, stroke.before, map.cells)) return;
    try history.recordTiles(stroke.map, stroke.before, map.cells);
}

/// What saving `uuid` of `scene` as a prefab makes: the prefab file — the entity as its root, without its
/// tag, place or parent, which stay the instance's; everything under it as the prefab's entities, their
/// tags their names and their places relative as before; an instance among them a nested instance with
/// its override entries — under fresh uuids, its parent links kept (`insertCopies`); and how many entities
/// under it become the prefab's. `error.PrefabEmpty` for an entity with nothing under it and nothing but a
/// tag, a place and a parent, which would make a prefab of nothing. Caller owns the file.
pub fn makePrefabFile(self: *Parts2D, scene: *const Scene, random: std.Random, uuid: EntityUuid) PrefabFileError!struct { file: Scene, under: usize } {
    const taken = try parenting.collectWithDescendants(Scene, self.allocator, scene, &.{uuid});
    defer self.allocator.free(taken);
    var fragment: Scene = .init(self.allocator);
    defer fragment.deinit();
    for (taken) |each| {
        var entity = scene.entity(each) orelse return error.EntityUnknown;
        if (each.eql(uuid)) {
            entity.tag = null;
            entity.parent = null;
            entity.transform = null;
            if (taken.len == 1 and engine.scene.storage.eql(Entity, entity, .{})) return error.PrefabEmpty;
        }
        try fragment.put(each, entity);
    }
    var entries: std.ArrayList(EntityUuid) = .empty;
    defer entries.deinit(self.allocator);
    try instances.appendEntriesOf(self.allocator, scene, taken, &entries);
    for (entries.items) |entry| try fragment.put(entry, scene.entity(entry).?);
    var file: Scene = .init(self.allocator);
    errdefer file.deinit();
    self.allocator.free(try file.insertCopies(random, &fragment));
    return .{ .file = file, .under = taken.len - 1 };
}

/// `uuid` made an instance of `prefab`, which was made from it (`makePrefabFile`): its own tag, parent and
/// place kept, everything else the prefab's, and what was under it — and the override entries of the
/// instances among them — gone, now the prefab's entities. One undo step.
pub fn replaceWithInstance(self: *Parts2D, scene: *Scene, uuid: EntityUuid, prefab: engine.asset.PrefabHandle) TreeError!void {
    const entity = scene.entity(uuid) orelse return;
    const taken = try parenting.collectWithDescendants(Scene, self.allocator, scene, &.{uuid});
    defer self.allocator.free(taken);
    var doomed: std.ArrayList(EntityUuid) = .empty;
    defer doomed.deinit(self.allocator);
    try instances.appendEntriesOf(self.allocator, scene, taken, &doomed);
    for (taken) |each| if (!each.eql(uuid)) try doomed.append(self.allocator, each);
    for (doomed.items) |each| _ = scene.destroy(each);
    try scene.replace(uuid, .{ .tag = entity.tag, .parent = entity.parent, .transform = entity.transform, .prefab = prefab });
    self.prefabs.forget(prefab);
}

/// Where in which prefab an override can be applied: what defines the entity at that level.
pub const ApplyTarget = struct {
    prefab: engine.asset.PrefabHandle,
    place: union(enum) {
        /// The prefab's root: what an instance's own components override.
        root,
        /// An entity of the prefab: what makes the entity.
        entity: PrefabEntityUuid,
        /// An override entry of the prefab, over an entity of one of its nested instances.
        entry: engine.scene2d.OverrideEntry,
    },
};

pub const ApplyTargets = engine.utils.BoundedArray(ApplyTarget, engine.scene2d.OverrideEntry.max_depth + 1);

/// Every prefab `uuid`'s values come from, outermost first, with where in each an override of it would go:
/// an instance's own prefab's root; for an entity under an instance, an override entry in each prefab on
/// its way down that nests the next, then its prefab entity in the prefab that has it — and, for an entity
/// that is itself a nested instance, that prefab's root. Empty for an entity no prefab gave values to, and
/// cut short at a prefab that cannot be had.
pub fn findApplyTargets(self: *Parts2D, scene: *const Scene, uuid: EntityUuid) ApplyTargets {
    var targets: ApplyTargets = .{};
    const origin = self.resolution.origins.get(uuid) orelse return targets;
    var handle = (scene.constGet(origin.instance, .prefab) orelse return targets).*;
    const path = origin.path.constSlice();
    if (path.len == 0) {
        targets.append(.{ .prefab = handle, .place = .root }) catch {};
        return targets;
    }
    for (path, 0..) |entity, depth| {
        const prefab = self.prefabs.get(handle) catch return targets;
        const key = entity.as(EntityUuid);
        if (depth == path.len - 1) {
            targets.append(.{ .prefab = handle, .place = .{ .entity = entity } }) catch return targets;
            if (prefab.file.constGet(key, .prefab)) |inner| targets.append(.{ .prefab = inner.*, .place = .root }) catch {};
            return targets;
        }
        const below = engine.scene2d.OverrideEntry.Path.fromSlice(path[depth + 1 ..]) catch return targets;
        targets.append(.{ .prefab = handle, .place = .{ .entry = .{ .instance = key, .path = below } } }) catch return targets;
        handle = (prefab.file.constGet(key, .prefab) orelse return targets).*;
    }
    return targets;
}

/// `uuid`'s own `component` written into the prefab `target` names, where it defines the entity, and the
/// override dropped from `scene`, now equal to what it inherits: everything made from that prefab that does
/// not override `component` follows, with no build (`SourceAssets` serves the file). The file keeps its
/// uuids and every other component, so its diff is this one. Dropping the override is a scene edit, one
/// undo step; the file is not the history's, so an undo brings the override back and the prefab keeps what
/// was applied. A prefab that cannot be read or written is a sentence in the status line, and nothing
/// changes.
pub fn applyToPrefab(self: *Parts2D, scene: *Scene, random: std.Random, uuid: EntityUuid, comptime component: Scene.Component, target: ApplyTarget) (engine.scene.storage.PutError || engine.scene.storage.ReplaceError)!void {
    const own = instances.findOwn(scene, &self.resolution, uuid) orelse return;
    const value = (scene.get(own, component) orelse return).*;
    const entry = RegistryIndex.find(RegistryIndex.Prefab, self.registry_index.prefabs, target.prefab) orelse {
        self.status.set("cannot apply: the registry has no prefab {f}", .{target.prefab});
        return;
    };
    const path = try self.registry_index.makeSourcePath(self.allocator, entry.source_path);
    defer self.allocator.free(path);
    var file = document_file.readScene(Scene, self.allocator, self.io, path) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => {
            self.status.set("cannot apply to {s}: {t}", .{ entry.name, err });
            return;
        },
    };
    defer file.deinit();
    const root = engine.scene2d.checkPrefab(self.allocator, &file) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => {
            self.status.set("cannot apply to {s}: {t}", .{ entry.name, err });
            return;
        },
    };
    switch (target.place) {
        .root => try file.set(root, component, value),
        .entity => |entity| {
            const key = entity.as(EntityUuid);
            if (!file.contains(key)) {
                self.status.set("cannot apply to {s}: it no longer has this entity", .{entry.name});
                return;
            }
            try file.set(key, component, value);
        },
        .entry => |overridden| {
            const existing = findEntry(&file, overridden);
            if (existing) |found| try file.set(found, component, value) else {
                var made: Entity = .{ .override_entry = overridden };
                @field(made, @tagName(component)) = value;
                _ = try file.create(random, made);
            }
        },
    }
    if (!try self.writePrefab(path, &file)) return;
    self.prefabs.forget(target.prefab);
    instances.revert(scene, &self.resolution, &.{uuid}, component);

    if (target.place != .root) return self.status.set("applied {t} to {s}", .{ component, entry.name });
    var following: usize = 0;
    var keeping: usize = 0;
    var others = engine.scene2d.findInstances(scene, target.prefab);
    while (others.next()) |other| {
        if (other.eql(uuid)) continue;
        if (scene.has(other, component)) keeping += 1 else following += 1;
    }
    self.status.set("applied {t} to {s}: {d} other {s}, {d} {s}", .{ component, entry.name, following, Status.pluralize(following, "instance follows", "instances follow"), keeping, Status.pluralize(keeping, "keeps its own", "keep their own") });
}

/// `file`'s override entry over the same entity as `overridden`, if it has one.
fn findEntry(file: *const Scene, overridden: engine.scene2d.OverrideEntry) ?EntityUuid {
    var entries = file.constQuery(&.{.override_entry});
    while (entries.next()) |entry| {
        const named = entry.override_entry.*;
        if (named.instance.eql(overridden.instance) and isSamePath(named.path.constSlice(), overridden.path.constSlice())) return entry.uuid;
    }
    return null;
}

fn isSamePath(a: []const PrefabEntityUuid, b: []const PrefabEntityUuid) bool {
    if (a.len != b.len) return false;
    for (a, b) |left, right| if (!left.eql(right)) return false;
    return true;
}

/// `file`, a prefab's entities, written to `path` — checked first by the rules a prefab's load applies
/// (`engine.scene2d.parsePrefab`), so nothing a load would refuse is written. Whether it was; the reason it
/// was not is in the status line.
fn writePrefab(self: *Parts2D, path: []const u8, file: *const Scene) std.mem.Allocator.Error!bool {
    var out: std.Io.Writer.Allocating = .init(self.allocator);
    defer out.deinit();
    var diagnostics: engine.scene.storage.Diagnostics = .{};
    file.save(&out.writer, &diagnostics) catch |err| switch (err) {
        // Written into memory: a write that fails is out of memory.
        error.WriteFailed => return error.OutOfMemory,
        else => {
            self.status.set("cannot write {s}: {t} {f}", .{ std.fs.path.basename(path), err, diagnostics });
            return false;
        },
    };
    var checked = engine.scene2d.parsePrefab(self.allocator, out.written(), null) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => {
            self.status.set("cannot write {s}: {t}", .{ std.fs.path.basename(path), err });
            return false;
        },
    };
    checked.deinit();
    utils.file.writeAtomically(self.io, path, out.written()) catch |err| {
        self.status.set("cannot write {s}: {t}", .{ std.fs.path.basename(path), err });
        return false;
    };
    return true;
}

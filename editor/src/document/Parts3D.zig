//! What a 3D document has that no other kind's does, and the steps only it takes: what a 3D scene's load
//! refuses beyond what every kind's does, its bodies fitted to its meshes, and where an entity from a
//! dropped asset or a paste lands. `Document(.scene3d)` holds one (`parts`) and asks it at the points it
//! asks a 2D document's (`Parts2D`), each answered as a 3D scene — no prefab instances, no prefab
//! documents, no tilemaps or animators — has it.

const std = @import("std");
const engine = @import("egg-9");
const fitting = @import("fitting.zig");
const history_file = @import("history.zig");
const Authoring = @import("Authoring.zig");
const Collections = @import("Collections.zig");
const RegistryIndex = @import("../assets/RegistryIndex.zig");
const Status = @import("../ui/Status.zig");

const math = engine.math;

const Parts3D = @This();
const Scene = engine.scene3d.Scene3D;
const Entity = Scene.Entity;
const Hierarchy = engine.scene.Hierarchy(Scene);
const History = history_file.History(Scene);
const EntityUuid = engine.asset.EntityUuid;

allocator: std.mem.Allocator,
status: *Status,

/// What a 3D document is: a scene, there being no 3D prefabs.
pub const Role = enum { scene };

/// Where a pasted or duplicated entity lands relative to its original: along +x and +z on the ground.
pub const copy_offset: math.Vec3f = .{ .x = 0.5, .y = 0, .z = 0.5 };

/// What rebuilding the view fails with: the placements, and out of memory.
pub const ViewError = Hierarchy.BuildError;

/// An asset an entity is made from: what is dropped from the Assets panel.
pub const Asset = union(enum) {
    mesh: engine.asset.MeshHandle,
};

pub fn init(self: *Parts3D, allocator: std.mem.Allocator, _: std.Io, _: engine.Assets, _: *const RegistryIndex, status: *Status, _: Role) void {
    self.* = .{ .allocator = allocator, .status = status };
}

pub fn deinit(_: *Parts3D) void {}

/// What is drawn, picked, outlined and listed: the scene itself.
pub fn drawn(_: *const Parts3D, scene: *const Scene) *const Scene {
    return scene;
}

/// Nothing to rebuild: the scene is drawn as it is.
pub fn refresh(_: *Parts3D, _: *const Scene) ViewError!void {}

pub fn findName(_: *const Parts3D, scene_path: []const u8) []const u8 {
    return std.fs.path.basename(scene_path);
}

pub fn isPrefab(_: *const Parts3D) bool {
    return false;
}

pub fn findPrefabRoot(_: *const Parts3D, _: *const Scene) ?EntityUuid {
    return null;
}

pub fn refuseAdding(_: *Parts3D, _: Entity) engine.scene.storage.PutError!bool {
    return false;
}

pub fn isInstance(_: *const Parts3D, _: *const Scene, _: EntityUuid) bool {
    return false;
}

pub fn isInstanceEntity(_: *const Parts3D, _: *const Scene, _: EntityUuid) bool {
    return false;
}

/// An entity's own components are its own.
pub fn findOwn(_: *const Parts3D, _: *const Scene, uuid: EntityUuid) ?EntityUuid {
    return uuid;
}

pub fn ensureOwn(_: *Parts3D, _: *Scene, _: std.Random, uuid: EntityUuid) engine.scene.storage.PutError!EntityUuid {
    return uuid;
}

pub fn removeOwn(_: *Parts3D, scene: *Scene, uuid: EntityUuid, comptime component: Scene.Component) void {
    _ = scene.remove(uuid, component);
}

pub fn isFromPrefab(_: *const Parts3D, _: *const Scene, _: EntityUuid, comptime _: Scene.Component) bool {
    return false;
}

pub fn isOverride(_: *const Parts3D, _: *const Scene, _: EntityUuid, comptime _: Scene.Component) bool {
    return false;
}

pub fn appendEntriesOf(_: *const Parts3D, _: std.mem.Allocator, _: *const Scene, _: []const EntityUuid, _: *std.ArrayList(EntityUuid)) std.mem.Allocator.Error!void {}

/// What a click on `hit` selects: `hit`.
pub fn findPicked(_: *const Parts3D, _: *const Scene, _: []const EntityUuid, hit: EntityUuid) EntityUuid {
    return hit;
}

/// `uuid`'s transform, to move it by.
pub fn ensureOwnTransform(_: *Parts3D, scene: *Scene, _: std.Random, uuid: EntityUuid) (engine.scene.storage.AddError || engine.scene.storage.PutError)!?*math.Transform3D {
    return scene.get(uuid, .transform);
}

/// An entity with no tag has no other name.
pub fn findLabel(_: *Parts3D, _: *const Scene, _: []const u8, _: EntityUuid) ?[]const u8 {
    return null;
}

/// The entity `asset` makes, placed by `transform` — relative to `parent`, when it has one: a mesh drawn
/// and casting shadows.
pub fn makeEntity(asset: Asset, transform: math.Transform3D, parent: ?EntityUuid) Entity {
    var entity: Entity = .{ .transform = transform, .parent = parent };
    switch (asset) {
        .mesh => |mesh| entity.mesh = .{ .mesh = mesh },
    }
    return entity;
}

/// Every fitted body refitted to the mesh its entity draws (`fitting.refitBodies3D`).
pub fn refit(_: *const Parts3D, scene: *Scene, authoring: *Authoring, owned: *const engine.AssetSet) void {
    fitting.refitBodies3D(scene, authoring, owned);
}

/// What the history diffs and writes back: the scene, its authoring and its collections.
pub fn subject(_: *Parts3D, scene: *Scene, authoring: *Authoring, collections: *Collections) History.Subject {
    return .{ .scene = scene, .authoring = authoring, .collections = collections };
}

/// A 3D scene is never a prefab's document.
pub fn savePrefab(_: *Parts3D, _: *const Scene, _: []const u8, _: *const Authoring) std.mem.Allocator.Error!?bool {
    return null;
}

/// Whether the scene is one a 3D scene's load refuses beyond what every kind's does — a starting camera
/// that is none, two suns, a stretched turn, a body physics would refuse — saying which entity in the
/// status line.
pub fn refuseSaving(self: *Parts3D, scene: *const Scene) std.mem.Allocator.Error!bool {
    var culprit: ?EntityUuid = null;
    engine.scene3d.check(self.allocator, scene, &culprit) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => {
            if (culprit) |uuid| {
                const label = if (scene.constGet(uuid, .tag)) |tag| tag.text() else "(untagged)";
                self.status.set("save refused: '{s}': {t}", .{ label, err });
            } else self.status.set("save refused: {t}", .{err});
            return true;
        },
    };
    return false;
}

/// A scene's save finished after its file: the status saying what was written.
pub fn finishSave(self: *Parts3D, entities: usize) std.mem.Allocator.Error!bool {
    self.status.set("saved {d} {s}", .{ entities, Status.pluralize(entities, "entity", "entities") });
    return true;
}

/// Nothing beside the scene to read back.
pub fn revert(_: *Parts3D, _: *History) std.mem.Allocator.Error!void {}

/// No stroke: there are no tilemaps.
pub fn endStroke(_: *Parts3D, _: *History) std.mem.Allocator.Error!void {}

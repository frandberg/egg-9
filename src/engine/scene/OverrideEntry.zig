//! What makes an authored entity an **override entry**: the entity of a prefab instance it overrides,
//! named by the instance — an entity of the same file — and the prefab entities down to it, one per
//! prefab nested on the way. The entry's other components are its overrides, each whole, as an
//! instance's own are of its prefab's root (`scene.resolve`). The entity it overrides is never in a
//! file: it is made when the instance is resolved (`scene.deriveNestedInstanceEntity`).

const std = @import("std");
const asset = @import("asset");
const utils = @import("utils");
const scene = @import("scenes.zig");
const prefab = @import("prefab.zig");

const Scene = scene.Scene;
const EntityUuid = asset.EntityUuid;
const PrefabEntityUuid = asset.PrefabEntityUuid;

/// How many prefabs deep an entity of an instance can be: its own prefab and three nested in turn.
pub const max_depth = 4;

/// The instance, an entity of the file holding this entry.
instance: EntityUuid,
/// The prefab entities from the instance's prefab down to the entity: one, unless the way passes
/// through a nested instance, whose prefab's entity comes next.
path: Path,

pub const Path = utils.BoundedArray(PrefabEntityUuid, max_depth);

/// Whether `uuid` is an override entry of `file`, not an entity of its own.
pub fn isOverrideEntry(file: *const Scene, uuid: EntityUuid) bool {
    return file.has(uuid, .override_entry);
}

/// The rules of a file's override entries, a scene's or a prefab's: each names an entity by a path at
/// least one prefab entity long (`error.EmptyOverridePath`), and holds only components an override may
/// replace (`scene.isOverridable`) — no tag, parent or prefab (`error.OverrideWithStructure`). Whether
/// its instance and path name an entity is resolution's to find out (`Resolution.stale`).
/// What `checkOverrides` refuses: an entry with no path, or one holding a place in the tree.
pub const CheckError = error{ EmptyOverridePath, OverrideWithStructure };

pub fn checkOverrides(file: *const Scene) CheckError!void {
    var entries = file.constQuery(&.{.override_entry});
    while (entries.next()) |entry| {
        if (entry.override_entry.path.len == 0) return error.EmptyOverridePath;
        const whole = file.entity(entry.uuid).?;
        inline for (comptime std.enums.values(Scene.Component)) |component| {
            if (comptime component == .override_entry or prefab.isOverridable(component)) continue;
            if (@field(whole, @tagName(component)) != null) return error.OverrideWithStructure;
        }
    }
}

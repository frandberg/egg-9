//! What makes an authored entity an **override entry**: the entity of a prefab instance it overrides,
//! named by the instance — an entity of the same file — and the prefab entities down to it, one per
//! prefab nested on the way. The entry's other components are its overrides, each whole, as an
//! instance's own are of its prefab's root (`scene.resolve`). The entity it overrides is never in a
//! file: it is made when the instance is resolved, under the uuid `deriveEntity` gives
//! (`scene.deriveInstanceEntity`).
//!
//! An entry has no tag, parent or prefab of its own (`error.OverrideWithStructure`): which entity it
//! is, where it hangs and what it is made from are its prefab's, and changing them is editing the
//! prefab. Referring only to an authored uuid and to prefab entities, it is copied with its instance by
//! `Store.insertCopies`, whose remap moves `instance` to the copy and, the path not being entities of
//! the file, leaves it alone.

const asset = @import("asset");
const utils = @import("utils");

const EntityUuid = asset.EntityUuid;
const PrefabEntityUuid = asset.PrefabEntityUuid;
const InstanceEntity = @This();

/// How many prefabs deep an entity of an instance can be: its own prefab and three nested in turn.
pub const max_depth = 4;

/// The instance, an entity of the file holding this entry.
instance: EntityUuid,
/// The prefab entities from the instance's prefab down to the entity: one, unless the way passes
/// through a nested instance, whose prefab's entity comes next.
path: Path,

pub const Path = utils.BoundedArray(PrefabEntityUuid, max_depth);

/// The uuid of the entity this entry overrides: `instance`'s, derived down `path`.
pub fn deriveEntity(self: InstanceEntity) EntityUuid {
    return derivePath(self.instance, self.path.constSlice());
}

/// The uuid of the entity made from the prefab entities `path`, in turn, of the instance `instance`.
pub fn derivePath(instance: EntityUuid, path: []const PrefabEntityUuid) EntityUuid {
    var uuid = instance;
    for (path) |entity| uuid = EntityUuid.derive(uuid, entity);
    return uuid;
}

//! Scenes: the authored side. What a scene is made from is its `SceneData` — entities holding the
//! engine's components and nothing else (`Components`), each found by its tag, and the settings it
//! has one of — which a scene asset's file holds and an editor edits; how it is stored and saved is
//! `storage` (`storage.Store(Components, Settings)`). What is here is the component set, the
//! settings, the rules scene data keeps — every entity tagged and placed, parents that name entities
//! of the scene, prefab instances made whole, a starting camera that is one — and loading it.
//!
//! An app loads one (`load`) and has a `Scene`: its data deserialized, each entity placed, its settings
//! applied, and the systems its entities draw and move in, empty until it spawns them there — in a
//! layout of its own, or through `engine.Entities`, the engine's entity system, opt-in.

const tags = @import("tags.zig");
const prefab = @import("prefab.zig");

pub const Components = @import("Components.zig");
/// What a scene holds one of beside its entities: its environment, clear colour, backdrops, gravity
/// and starting camera. See `Settings.zig`.
pub const Settings = @import("Settings.zig");
/// What a scene is made from: entities of the engine's components, and its settings — what a scene
/// asset's file holds, and what an editor edits. One whole entity, every component optional, is
/// `SceneData.Entity`.
pub const SceneData = storage.Store(Components, Settings);
/// How authored entities are stored and saved, generic over the component set. See `storage/storage.zig`.
pub const storage = @import("storage/storage.zig");
/// What code finds an entity by. See `tag.zig`.
pub const Tag = @import("tag.zig").Tag;

/// A scene running for an app whose entities are `Id`s: its systems, its settings, its camera. See
/// `scene.zig`.
pub const Scene = @import("scene.zig").Scene;
/// Load the scene asset `handle`, ready to spawn. See `load.zig`.
pub const load = @import("load.zig").load;
/// Where an entity is drawn — the world, or the screen layer — and what the screen layer refuses.
/// See `space.zig`.
pub const findSpace = @import("space.zig").findSpace;
pub const findScreenConflict = @import("space.zig").findScreenConflict;

/// Whose a tag is, and which tags two entities share. See `tags.zig`.
pub const TagConflict = tags.TagConflict;
pub const findTagConflicts = tags.findTagConflicts;
pub const findTagOwner = tags.findTagOwner;
pub const findUntagged = tags.findUntagged;

/// Which entities are whose, and where each is in the world. See `hierarchy.zig`.
pub const Hierarchy = @import("hierarchy.zig").Hierarchy;
pub const BrokenParent = @import("hierarchy.zig").BrokenParent;
pub const findUntransformed = @import("hierarchy.zig").findUntransformed;

/// The prefabs a scene's instances name, each loaded and parsed once, its failure kept too — what
/// `resolveInstances` makes instances whole from. See `Prefabs.zig`.
pub const Prefabs = @import("Prefabs.zig");
pub const Prefab = prefab.Prefab;
pub const parsePrefab = prefab.parsePrefab;
pub const checkPrefab = prefab.checkPrefab;
pub const findPrefabRoot = prefab.findPrefabRoot;
pub const resolve = prefab.resolve;
pub const isOverridable = prefab.isOverridable;
pub const MissingPrefab = prefab.MissingPrefab;
pub const resolveInstances = prefab.resolveInstances;
pub const Resolution = prefab.Resolution;
pub const Origin = prefab.Origin;
pub const deriveInstanceEntity = prefab.deriveInstanceEntity;
pub const deriveNestedInstanceEntity = prefab.deriveNestedInstanceEntity;
pub const findInstanceEntity = prefab.findInstanceEntity;
pub const includesPrefab = prefab.includesPrefab;
pub const findInstances = prefab.findInstances;
pub const Instances = prefab.Instances;
/// An override entry's component — which entity of an instance it overrides — and its rules. See
/// `OverrideEntry.zig`.
pub const OverrideEntry = @import("OverrideEntry.zig");
pub const isOverrideEntry = OverrideEntry.isOverrideEntry;
pub const checkOverrides = OverrideEntry.checkOverrides;

/// The box around what a scene draws. See `bounds.zig`.
pub const measureDrawnBounds = @import("bounds.zig").measureDrawnBounds;

test {
    _ = @import("Components.zig");
    _ = @import("tags.zig");
    _ = @import("hierarchy.zig");
    _ = @import("prefab.zig");
    _ = @import("OverrideEntry.zig");
    _ = @import("Prefabs.zig");
    _ = @import("load.zig");
    _ = @import("bounds.zig");
    _ = @import("Settings.zig");
    _ = @import("scene.zig");
    _ = @import("tag.zig");
    _ = @import("storage/storage.zig");
    _ = @import("space.zig");
}

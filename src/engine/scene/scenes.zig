//! Scenes. An app loads one (`load`) and has a running `Scene`: everything it draws and simulates,
//! by entity, rendered through its camera. What a scene is made from is its `SceneData` — entities
//! holding the engine's components and nothing else (`Components`), each found by its tag, and the
//! settings it has one of — which a scene asset's file holds and an editor edits.
//!
//! How scene data is stored and saved is `engine.entities` (`entities.Store(Components, Settings)`).
//! What is here is the component set, the settings, the rules scene data keeps — every entity tagged
//! and placed, parents that name entities of the scene, prefab instances made whole, a starting camera
//! that is one — and the running scene.

const entities = @import("../entities/entities.zig");
const tags = @import("tags.zig");
const prefab = @import("prefab.zig");

pub const Components = @import("Components.zig");
/// What a scene holds one of beside its entities: its environment, clear colour, backdrops, gravity
/// and starting camera. See `Settings.zig`.
pub const Settings = @import("Settings.zig");
/// What a scene is made from: entities of the engine's components, and its settings — what a scene
/// asset's file holds, and what an editor edits. One whole entity, every component optional, is
/// `SceneData.Entity`.
pub const SceneData = entities.Store(Components, Settings);

/// A scene running: everything it draws and simulates, kept, moved and removed by entity, rendered
/// through its camera. See `Scene.zig`.
pub const Scene = @import("Scene.zig");
/// Load the scene asset `handle` and run it. See `load.zig`.
pub const load = @import("load.zig").load;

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
    _ = @import("Scene.zig");
}

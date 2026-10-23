//! Scenes, as an app uses them: entities holding the engine's components and nothing else
//! (`Components`), each found by its tag. An app loads a `Scene` (`loadAsset`), queries it and builds
//! its live world from it; an editor edits it.
//!
//! How a scene is stored and saved is `engine.entities` (`entities.Store(Components, Settings)`). What
//! is here is the component set, the settings a scene holds one of, and the rules a whole scene keeps:
//! every entity tagged and placed, parents that name entities of the scene, prefab instances made
//! whole, a starting camera that is one.

const entities = @import("../entities/entities.zig");
const tags = @import("tags.zig");
const prefab = @import("prefab.zig");

pub const Components = @import("Components.zig");
/// What a scene holds one of beside its entities: its environment, clear colour, backdrops, gravity
/// and starting camera. See `Settings.zig`.
pub const Settings = @import("Settings.zig");
/// A scene of the engine's components and settings: what a scene asset holds. One whole entity, every
/// component optional, is `Scene.Entity`.
pub const Scene = entities.Store(Components, Settings);

/// Load a scene asset, every prefab instance made whole. See `load.zig`.
pub const loadAsset = @import("load.zig").loadAsset;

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

/// A scene staged: everything it draws and simulates, kept, moved and removed by entity. See
/// `Stage.zig`.
pub const Stage = @import("Stage.zig");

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
    _ = @import("Stage.zig");
}

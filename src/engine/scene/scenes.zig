//! Scenes: the authored side. A `Scene` is a scene asset deserialized — entities holding the
//! engine's components and nothing else (`Components`), each found by its tag, and the settings it
//! has one of — what a scene file holds and an editor edits; how it is stored and saved is `storage`
//! (`storage.Store(Components, Settings)`). What is here is the component set, the settings, the
//! rules a scene keeps — every entity tagged and placed, parents that name entities of the scene,
//! prefab instances made whole, a starting camera that is one — and loading one (`load`, or without
//! blocking, `SceneLoad`).
//!
//! Nothing here runs: a scene's entities are spawned into the systems by `engine.World2D`, the engine's
//! live world, opt-in, or by an app's own.

const tags = @import("tags.zig");
const prefab = @import("prefab.zig");

pub const Components = @import("Components.zig");
/// What a scene holds one of beside its entities: its environment, clear colour, backdrops, gravity
/// and starting camera. See `Settings.zig`.
pub const Settings = @import("Settings.zig");
/// A scene asset deserialized: entities of the engine's components, and its settings — what a scene
/// file holds, and what an editor edits. One whole entity, every component optional, is
/// `Scene.Entity`.
pub const Scene = storage.Store(Components, Settings);
/// How authored entities are stored and saved, generic over the component set. See `storage/storage.zig`.
pub const storage = @import("storage/storage.zig");
/// What code finds an entity by. See `tag.zig`.
pub const Tag = @import("tag.zig").Tag;

/// Load the scene asset `handle`, deserialized and checked, its prefab instances made whole. See
/// `load.zig`.
pub const load = @import("load.zig").load;
/// What `load` fails with.
pub const LoadError = @import("load.zig").LoadError;
/// A scene asset requested without blocking, polled until it and what spawning it loads are ready.
/// See `SceneLoad.zig`.
pub const SceneLoad = @import("SceneLoad.zig");
/// What a scene needs loaded to be spawned. See `dependencies.zig`.
pub const findAssets = @import("dependencies.zig").findAssets;
/// An animator asset read and written: its file, the scene format's way. See `animator_file.zig`.
pub const loadAnimator = @import("animator_file.zig").loadAnimator;
pub const parseAnimator = @import("animator_file.zig").parseAnimator;
pub const saveAnimator = @import("animator_file.zig").saveAnimator;
/// What `loadAnimator` fails with, and `parseAnimator`.
pub const AnimatorLoadError = @import("animator_file.zig").LoadError;
pub const AnimatorParseError = @import("animator_file.zig").ParseError;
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
/// What the prefab calls fail with: `parsePrefab`, `checkPrefab`, `findPrefabRoot`,
/// `resolveInstances` and `findInstanceEntity`.
pub const PrefabParseError = prefab.ParseError;
pub const PrefabCheckError = prefab.CheckError;
pub const PrefabRootError = prefab.RootError;
pub const ResolveError = prefab.ResolveError;
pub const FindInstanceEntityError = prefab.FindInstanceEntityError;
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
    _ = @import("tag.zig");
    _ = @import("storage/storage.zig");
    _ = @import("space.zig");
    _ = @import("animator_file.zig");
    _ = @import("dependencies.zig");
    _ = @import("SceneLoad.zig");
}

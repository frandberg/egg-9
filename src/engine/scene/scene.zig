//! Scenes, as an app uses them: entities holding the engine's components and nothing else
//! (`Components`), a tagged entity findable by its tag. An app loads a `Scene`, queries it and builds
//! its live world from it; an editor edits it.
//!
//! **What a scene holds is this; how it is stored and saved is `engine.entities`** —
//! `entities.Store(Components)`, generic so its rules are tested on component sets of their own, and
//! below the systems. This is the one set the engine fixes on top of it.

const entities = @import("../entities/entities.zig");
const tags = @import("tags.zig");
const prefab = @import("prefab.zig");

pub const Components = @import("Components.zig");
/// A scene of the engine's components: what a scene asset holds. One whole entity, every component
/// optional, is `Scene.Entity`.
pub const Scene = entities.Store(Components);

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

/// Prefab instances made whole. See `prefab.zig`.
pub const Prefabs = @import("Prefabs.zig");
pub const parsePrefab = prefab.parsePrefab;
pub const resolve = prefab.resolve;
pub const MissingPrefab = prefab.MissingPrefab;
pub const resolveInstances = prefab.resolveInstances;
pub const findInstances = prefab.findInstances;
pub const Instances = prefab.Instances;

/// The box around what a scene draws. See `bounds.zig`.
pub const measureDrawnBounds = @import("bounds.zig").measureDrawnBounds;
/// How a scene is lit and tonemapped. See `environment.zig`.
pub const findEnvironment = @import("environment.zig").findEnvironment;

test {
    _ = @import("Components.zig");
    _ = @import("tags.zig");
    _ = @import("hierarchy.zig");
    _ = @import("prefab.zig");
    _ = @import("Prefabs.zig");
    _ = @import("load.zig");
    _ = @import("bounds.zig");
    _ = @import("environment.zig");
}

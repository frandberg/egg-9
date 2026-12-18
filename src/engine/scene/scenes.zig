//! What every kind of scene shares: how authored entities are stored and saved (`storage`), the tag
//! code finds an entity by, the rules about tags, and the hierarchy parents make — each generic over
//! the authored set, a `storage.Store` of a kind's components. The kinds are namespaces of their own:
//! `scene2d`, a 2D scene's components, its rules, its prefabs and its loading.

/// How authored entities are stored and saved, generic over the component set. See `storage/storage.zig`.
pub const storage = @import("storage/storage.zig");
/// What code finds an entity by. See `tag.zig`.
pub const Tag = @import("tag.zig").Tag;
/// An entity's game components, opaque: the JSON a scene file holds under `game`. See
/// `GameComponents.zig`.
pub const GameComponents = @import("GameComponents.zig");

/// Whose a tag is, and which tags two entities share, in any kind of scene. See `tags.zig`.
pub const TagConflict = @import("tags.zig").TagConflict;
pub const findTagConflicts = @import("tags.zig").findTagConflicts;
pub const findTagOwner = @import("tags.zig").findTagOwner;
pub const findUntagged = @import("tags.zig").findUntagged;
pub const checkTagComponent = @import("tags.zig").checkTagComponent;

/// Which entities are whose, and where each is in the world, for any kind of scene. See
/// `hierarchy.zig`.
pub const Hierarchy = @import("hierarchy.zig").Hierarchy;
pub const BrokenParent = @import("hierarchy.zig").BrokenParent;
pub const findUntransformed = @import("hierarchy.zig").findUntransformed;

/// Which kind a scene asset is, before loading it as one. See `format.zig`.
pub const LoadFormatError = @import("format.zig").LoadFormatError;
pub const loadFormat = @import("format.zig").loadFormat;

test {
    _ = @import("storage/storage.zig");
    _ = @import("tag.zig");
    _ = @import("GameComponents.zig");
    _ = @import("tags.zig");
    _ = @import("hierarchy.zig");
    _ = @import("dependencies.zig");
    _ = @import("format.zig");
}

//! The tag component: what code finds an entity by.

const utils = @import("utils");

/// The entity's tag: what code finds it by, as a constant the build generates
/// (`asset_names.level_entities.player`), and what an editor lists it as. **Every entity of a scene
/// has one, one entity's within its scene, and never empty**; a prefab's entity has none, each
/// instance having its own. The uuid is the entity's identity; the tag is a name for it a person
/// chose.
///
/// Stored under `asset.scene.tag_component`, where the build reads it without the engine, so a
/// `Store` refuses an empty one there as it reads or writes a file (`error.EmptyTag`). The rules
/// about a whole scene — no two entities sharing one, none untagged — are `engine.scene`'s
/// (`findTagConflicts`, `findUntagged`).
pub const Tag = utils.BoundedString(32);

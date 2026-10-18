//! The tag component: what code finds an entity by.

const utils = @import("utils");

/// The entity's tag: what code finds it by, as a constant the build generates
/// (`asset_names.level_entities.player`), and what an editor lists it as. **One entity's within its
/// scene, and never empty** — "no tag" is the component being absent. The uuid is the entity's
/// identity; the tag is a name for it that a person chose.
///
/// Stored under `asset.scene.tag_component`, where the build reads it without the engine, so a
/// `Store` refuses an empty one there as it reads or writes a file (`error.EmptyTag`); that two
/// entities share one is a question about the whole scene (`engine.scene.findTagConflicts`).
pub const Tag = utils.BoundedString(32);

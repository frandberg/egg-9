//! **Authored** entities and how they are stored and saved: a uuid plus components, at most one of
//! each type, keyed by uuid, in the JSON format a scene file holds. Generic over the component set and
//! what the file holds one of beside them (`Store(Components, Settings)`); a scene's are
//! `engine.scene`'s (`scene.SceneData = Store(scene.Components, scene.Settings)`). The components every system consumes, `Transform` and `Tag`, are here.
//!
//! This is the authored side only, and it is **not a runtime ECS**. There are two kinds of entity,
//! and this namespace knows only the first:
//!
//! - **Authored** — components: plain data, what a level file holds and what an editor edits.
//!   Entities refer to each other by `EntityUuid`, in memory as well as on disk.
//! - **Live** — whatever the app works with: a fat struct, pointers, handles into systems, caches, a
//!   layout of its own choosing, in a `SlotMap(.entity, …)` or anything else. The engine never sees it.
//!
//! Turning one into the other is the app's: it loads a scene, queries it and builds its live world,
//! and the engine spawns nothing. The one subtle part is to reserve a live slot for every entity
//! before building any, so a reference may name an entity later in the file; the "a live world is
//! built from a loaded scene" test in `store_test.zig` is the pattern.
//!
//! A scene reaches an app as an **asset** (registered with `asset-reg -- add --scene=…`), as bytes:
//! `engine.scene.load` is the one-call path, which also resolves prefab instances and runs the scene,
//! and `Store.parse` the primitive under it.

/// Where an entity is, which way it turns and how large it is, relative to its parent. See `Transform.zig`.
pub const Transform = @import("Transform.zig");
/// Where an entity is in the world: computed from authored transforms, never stored, and what every
/// system places a component by. See `WorldTransform.zig`.
pub const WorldTransform = @import("WorldTransform.zig");
/// What code finds an entity by. See `tag.zig`.
pub const Tag = @import("tag.zig").Tag;
/// Authored entities of a component set, keyed by uuid, and a file's settings. See `store.zig`.
pub const Store = @import("store.zig").Store;
/// What `Store.save` fails with: the writer's errors, a non-finite float, text that is not UTF-8, an
/// empty tag, or out of memory.
pub const SaveError = @import("store.zig").SaveError;

const serialize = @import("serialize.zig");
/// Where a `save` or `load` failed: the field path and the entity. Pass one to either to find out.
pub const Diagnostics = serialize.Diagnostics;
/// Whether two authored values — components, whole `Store.Entity` values — hold the same data. Use
/// it rather than `std.meta.eql`, which compares a `BoundedString`'s undefined tail.
pub const eql = @import("values.zig").eql;
/// A starting value for a type: each field's own default, a union's first variant — what a component
/// added at run time, or a variant switched to, starts as.
pub const makeDefault = @import("values.zig").makeDefault;

test {
    _ = @import("Transform.zig");
    _ = @import("WorldTransform.zig");
    _ = @import("tag.zig");
    _ = @import("store.zig");
    _ = @import("serialize.zig");
    _ = @import("values.zig");
    _ = @import("store_test.zig");
}

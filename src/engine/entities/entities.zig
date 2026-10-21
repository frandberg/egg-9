//! **Authored** entities and how they are stored and saved: a uuid plus components, at most one of
//! each type, keyed by uuid, in the JSON format a scene file holds — generic over the component set
//! (`Store(Components)`), with the components every system consumes, `Transform` and `Tag`.
//!
//! **This is the machinery; what a scene holds is `engine.scene`**, which fixes the component set to
//! the engine's (`scene.Scene = Store(scene.Components)`). Generic so its rules are tested on sets of
//! their own (`store_test.zig`), and below the systems: the renderer imports `Transform` from here,
//! and `engine.scene` names the renderer's components.
//!
//! **Named for what it holds, not for scenes — a rename.** It was `engine.scene`, which then meant
//! both "the storage" and, once the set was closed, "what an app loads"; the second kept the name.
//!
//! This is the authored side only, and it is **not a runtime ECS**. There are two kinds of entity,
//! and this namespace knows only the first:
//!
//! - **Authored** — these components: plain data, what a level file holds and what an editor edits.
//!   Components are what let an editor know what a thing *is* — a transform to put a gizmo on, a
//!   colour to pick, a tilemap to paint — where a fat struct only had field names. Entities refer to
//!   each other by `EntityUuid`, in memory as well as on disk, so there is nothing to translate when
//!   saving.
//! - **Live** — whatever the app works with: a fat struct, pointers, handles into systems, caches, a
//!   layout of its own choosing, in a `SlotMap(.entity, …)` or anything else. The engine never sees it.
//!
//! Turning one into the other is app logic. The app loads a scene, queries it, and builds its live
//! world — the `src/runtime/` module plays no part, and the engine spawns nothing, because what an
//! authored entity becomes is the decision the app exists to make. The "a live world is built from a
//! loaded scene" test in `store_test.zig` is the pattern, including the one subtle part: reserve a live
//! slot for every entity before building any, so a reference may point at an entity later in the file.
//!
//! This is Handmade Hero's stored/sim entity split: compact stored entities, unpacked into the form
//! the frame works on, references remapped on the way.
//!
//! A scene reaches an app as an **asset** (registered with `asset-reg -- add --scene=…`), as bytes —
//! `engine.scene.loadAsset` is the one-call path, which also resolves prefab instances, and `parse`
//! here the primitive under it. Bytes because `core.Assets` cannot see this module.

/// Where an entity is, which way it turns and how large it is, relative to its parent. See `Transform.zig`.
pub const Transform = @import("Transform.zig");
/// Where an entity is in the world: computed from authored transforms, never stored, and what every
/// system places a component by. See `WorldTransform.zig`.
pub const WorldTransform = @import("WorldTransform.zig");
/// What code finds an entity by. See `tag.zig`.
pub const Tag = @import("tag.zig").Tag;
/// Authored entities of a component set, keyed by uuid. See `store.zig`.
pub const Store = @import("store.zig").Store;
pub const SaveError = @import("store.zig").SaveError;

const serialize = @import("serialize.zig");
/// Where a `save` or `load` failed: the field path and the entity. Pass one to either to find out.
pub const Diagnostics = serialize.Diagnostics;
/// Whether two authored values — components, whole `Store.Entity` values — hold the same data. Not
/// `std.meta.eql`, which compares a `BoundedString`'s undefined tail; see `values.zig`.
pub const eql = @import("values.zig").eql;
/// A starting value for a type: each field's own default, a union's first variant — what a component
/// added at run time, or a variant switched to, starts as; see `values.zig`.
pub const defaultValue = @import("values.zig").defaultValue;

test {
    _ = @import("Transform.zig");
    _ = @import("WorldTransform.zig");
    _ = @import("tag.zig");
    _ = @import("store.zig");
    _ = @import("serialize.zig");
    _ = @import("values.zig");
    _ = @import("store_test.zig");
}

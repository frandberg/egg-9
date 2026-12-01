//! How **authored** entities are stored and saved: a uuid plus components, at most one of each type,
//! keyed by uuid, in the JSON format a scene file holds. Generic over the component set and what the
//! file holds one of beside them (`Store(Components, Settings, format)`); a scene's are `engine.scene`'s
//! (`scene2d.Scene2D = Store(scene2d.Components, scene2d.Settings, .scene)`).
//!
//! This is the authored side only, and it is **not a runtime ECS**. There are two kinds of entity,
//! and this namespace knows only the first:
//!
//! - **Authored** — components: plain data, what a level file holds and what an editor edits.
//!   Entities refer to each other by `EntityUuid`, in memory as well as on disk.
//! - **Live** — whatever the app works with: a fat struct, pointers, handles into systems, caches, a
//!   layout of its own choosing, in a `SlotMap(.entity, …)` or anything else. The engine never sees it.
//!
//! Turning one into the other is `engine.World2D`'s, opt-in, or the app's own. Nothing here spawns
//! anything.
//!
//! A scene reaches an app as an **asset** (registered with `asset-reg -- add --scene=…`), as bytes:
//! `engine.scene2d.load` is the one-call path, which also checks the scene and resolves its prefab instances,
//! and `Store.parse` the primitive under it.

/// Authored entities of a component set, keyed by uuid, and a file's settings. See `store.zig`.
pub const Store = @import("store.zig").Store;
/// What `Store.save` fails with: the writer's errors, a non-finite float, text that is not UTF-8, an
/// empty tag, or out of memory.
pub const SaveError = @import("store.zig").SaveError;
/// What writing an authored value fails with: the writer's errors, a non-finite float, and text that is
/// not UTF-8.
pub const WriteError = @import("serialize.zig").WriteError;
/// What reading a scene file fails with. See `store.zig`.
pub const LoadError = @import("store.zig").LoadError;
/// What adding an entity fails with: out of memory, and a uuid already taken.
pub const PutError = @import("store.zig").PutError;
/// What adding a component to an entity fails with.
pub const AddError = @import("store.zig").AddError;
/// What changing an entity fails with: out of memory, and a uuid that names none.
pub const ReplaceError = @import("store.zig").ReplaceError;

const serialize = @import("serialize.zig");
/// Where a `save` or `load` failed: the field path and the entity. Pass one to either to find out.
pub const Diagnostics = serialize.Diagnostics;
/// One authored value read from or written to JSON by reflection, by the rules a component's fields
/// keep: what a file of the format's other than a scene — an animator's — is read and written by.
pub const readValue = serialize.readValue;
pub const writeValue = serialize.writeValue;
/// Whether two authored values — components, whole `Store.Entity` values — hold the same data. Use
/// it rather than `std.meta.eql`, which compares a `BoundedString`'s undefined tail.
pub const eql = @import("values.zig").eql;
/// A starting value for a type: each field's own default, a union's first variant — what a component
/// added at run time, or a variant switched to, starts as.
pub const makeDefault = @import("values.zig").makeDefault;

test {
    _ = @import("store.zig");
    _ = @import("serialize.zig");
    _ = @import("values.zig");
    _ = @import("store_test.zig");
}

//! Which bodies a query or a cast may find: every one of `World`'s questions about what is where
//! (`castRay`, `castShape`, `castBody`, `queryPoint`, `queryAabb`) takes one.
//!
//! **One filter for every query**, so "what is under the cursor" and "what is below the player" are
//! asked the same way. The defaults find every solid body: sensors are left out, since a query is
//! nearly always asking what is in the way — a coin is not ground — as Godot's queries do by default.

const utils = @import("utils");
const Layers = @import("Layers.zig");

const QueryFilter = @This();

/// The layers a body must be on to be found. One-sided, unlike a pair of bodies colliding: the query
/// has no layer of its own for the body's mask to refuse.
mask: Layers = .all,
/// Whether sensors are found.
sensors: bool = false,
/// A body never found — usually the asker's own.
exclude: ?utils.SlotHandle(.body) = null,

/// Whether a body with this handle, layer and sensor flag may be found.
pub fn admits(self: QueryFilter, handle: utils.SlotHandle(.body), layer: Layers, sensor: bool) bool {
    if (sensor and !self.sensors) return false;
    if (self.exclude) |excluded| if (excluded.eql(handle)) return false;
    return layer.overlaps(self.mask);
}

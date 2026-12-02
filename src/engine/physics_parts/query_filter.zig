//! Which bodies a query or a cast may find, for a simulation whose bodies are named by `Handle`: every
//! one of its questions about what is where takes one.
//!
//! The defaults, `.{}`, find every solid body: sensors are left out, since a query nearly always asks
//! what is in the way, and a coin is not ground.

const Layers = @import("Layers.zig");

/// The filter for a simulation's queries, its bodies named by `Handle` (one with `eql`).
pub fn QueryFilter(comptime Handle: type) type {
    return struct {
        const Self = @This();

        /// The layers a body must be on to be found. One-sided, unlike a pair of bodies colliding: the
        /// query has no layer of its own for the body's mask to refuse.
        mask: Layers = .all,
        /// Whether sensors are found.
        sensors: bool = false,
        /// A body never found — usually the asker's own.
        exclude: ?Handle = null,

        /// Whether a body with this handle, layer and sensor flag may be found.
        pub fn admits(self: Self, handle: Handle, layer: Layers, sensor: bool) bool {
            if (sensor and !self.sensors) return false;
            if (self.exclude) |excluded| if (excluded.eql(handle)) return false;
            return layer.overlaps(self.mask);
        }
    };
}

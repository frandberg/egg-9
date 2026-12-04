//! What every physics system shares, in every one's terms: the collision layers a body is on and
//! collides with, and the filter a query finds bodies by. See `src/engine/CLAUDE.md`'s `physics_parts/`.

/// Collision layers as bits: a body's `layer` and `mask`. See `Layers.zig`.
pub const Layers = @import("Layers.zig");
/// Which bodies a simulation's queries and casts may find, for a simulation's body handle. See
/// `query_filter.zig`.
pub const QueryFilter = @import("query_filter.zig").QueryFilter;

test {
    _ = @import("Layers.zig");
    _ = @import("query_filter.zig");
    _ = @import("user.zig");
}

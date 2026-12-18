//! What every physics system shares, in every one's terms: who moves a body, the collision layers it is
//! on and collides with, and the filter a query finds bodies by. See `src/engine/CLAUDE.md`'s `physics_parts/`.

/// Who moves a body: static, kinematic or dynamic. See `kind.zig`.
pub const Kind = @import("kind.zig").Kind;
/// Collision layers as bits: a body's `layer` and `mask`. See `Layers.zig`.
pub const Layers = @import("Layers.zig");
/// Which bodies a simulation's queries and casts may find, for a simulation's body handle. See
/// `query_filter.zig`.
pub const QueryFilter = @import("query_filter.zig").QueryFilter;

test {
    _ = @import("kind.zig");
    _ = @import("Layers.zig");
    _ = @import("query_filter.zig");
    _ = @import("user.zig");
}

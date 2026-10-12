//! 2D collision detection: shapes, a world of bodies, and the contacts between them. Detection only —
//! see `World` for why, and `src/engine/CLAUDE.md`'s `physics/` section for the design.

pub const Collider = @import("shapes.zig").Collider;
pub const Shape = @import("shapes.zig").Shape;
/// A collider resolved to world space, with bounds and point containment.
pub const Placed = @import("shapes.zig").Placed;
pub const Manifold = @import("narrow.zig").Manifold;
/// The narrow phase on its own, for a game testing two shapes without a world.
pub const collide = @import("narrow.zig").collide;
pub const World = @import("World.zig").World;
pub const BodyHandle = @import("World.zig").BodyHandle;

test {
    _ = @import("shapes.zig");
    _ = @import("narrow.zig");
    _ = @import("broad.zig");
    _ = @import("World.zig");
}

//! 3D physics: shapes, a simulation of bodies, the contacts between them, and the step that moves
//! dynamic bodies and slides kinematic ones. See `src/engine/CLAUDE.md`'s `physics3d/` section for the
//! design.

pub const Collider = @import("shapes.zig").Collider;
pub const Shape = @import("shapes.zig").Shape;
/// A collider placed in the world: what the narrow phase and the queries work on.
pub const Placed = @import("shapes.zig").Placed;
/// What a mesh shape is placed from beside its collider.
pub const MeshSource = @import("shapes.zig").MeshSource;
/// How two shapes touch: a normal and up to four points.
pub const Manifold = @import("narrow/manifold.zig").Manifold;
/// The narrow phase on its own, for two convex shapes without a simulation.
pub const collide = @import("narrow/manifold.zig").collide;

test {
    _ = @import("shapes.zig");
    _ = @import("narrow/closest.zig");
    _ = @import("narrow/gjk.zig");
    _ = @import("narrow/manifold.zig");
    _ = @import("narrow/clip.zig");
    _ = @import("narrow/triangle.zig");
    _ = @import("mesh/tree.zig");
    _ = @import("mesh/contacts.zig");
    _ = @import("fixtures.zig");
    _ = @import("broad/DynamicTree.zig");
    _ = @import("broad/BroadPhase.zig");
}

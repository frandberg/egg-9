//! 3D physics: shapes, a simulation of bodies, the contacts between them, and the step that moves
//! dynamic bodies and slides kinematic ones. See `src/engine/CLAUDE.md`'s `physics3d/` section for the
//! design.

pub const Collider = @import("shapes.zig").Collider;
pub const Shape = @import("shapes.zig").Shape;
/// A collider placed in the world: what the narrow phase and the queries work on.
pub const Placed = @import("shapes.zig").Placed;
/// What a mesh shape is placed from beside its collider.
pub const MeshSource = @import("shapes.zig").MeshSource;
pub const Simulation = @import("simulation.zig").Simulation;
pub const BodyHandle = @import("simulation.zig").BodyHandle;
pub const Kind = @import("simulation.zig").Kind;
/// Which bodies a simulation's queries and casts may find (`engine.physics_parts.QueryFilter`).
pub const QueryFilter = @import("simulation.zig").QueryFilter;
/// The authored part of a body — an entity's `body` component. `Simulation.addFromDesc` makes it a body.
pub const BodyDesc = @import("BodyDesc.zig");
/// Casts on their own: how far a point (`castPoint`) or a shape (`cast`) moves before meeting another.
pub const Cast = @import("casts.zig").Cast;
pub const cast = @import("casts.zig").cast;
pub const castPoint = @import("casts.zig").castPoint;
/// What `Simulation.drawDebug` draws with: its colors, a normal's length, a circle's sides.
pub const DebugStyle = @import("debug_draw.zig").DebugStyle;
/// What the debug view draws through, which physics declares and whoever owns a renderer fills. See
/// `DebugDrawer.zig`.
pub const DebugDrawer = @import("DebugDrawer.zig");
/// How two shapes touch: a normal and up to four points.
pub const Manifold = @import("narrow/manifold.zig").Manifold;
/// The narrow phase on its own, for two convex shapes without a simulation.
pub const collide = @import("narrow/manifold.zig").collide;

test {
    _ = @import("shapes.zig");
    _ = @import("narrow/closest.zig");
    _ = @import("narrow/gjk.zig");
    _ = @import("narrow/manifold.zig");
    _ = @import("narrow/rounded.zig");
    _ = @import("narrow/box_box.zig");
    _ = @import("narrow/clip.zig");
    _ = @import("narrow/triangle.zig");
    _ = @import("mesh/tree.zig");
    _ = @import("mesh/contacts.zig");
    _ = @import("fixtures.zig");
    _ = @import("broad/DynamicTree.zig");
    _ = @import("broad/BroadPhase.zig");
    _ = @import("casts.zig");
    _ = @import("simulation.zig");
    _ = @import("BodyDesc.zig");
    _ = @import("simulation_test.zig");
    _ = @import("slide_test.zig");
    _ = @import("dynamics_test.zig");
    _ = @import("sleep_test.zig");
    _ = @import("invariants_test.zig");
    _ = @import("DebugDrawer.zig");
    _ = @import("debug_draw.zig");
}

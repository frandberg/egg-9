//! 2D physics: shapes, a simulation of bodies, the contacts between them, and the step that moves dynamic
//! bodies and slides kinematic ones. See `Simulation`, and `src/engine/CLAUDE.md`'s `physics2d/` section for
//! the design.

pub const Collider = @import("shapes.zig").Collider;
pub const Shape = @import("shapes.zig").Shape;
pub const PolygonPoints = @import("shapes.zig").PolygonPoints;
pub const max_polygon_points = @import("shapes.zig").max_polygon_points;
pub const regularPolygon = @import("shapes.zig").regularPolygon;
/// A collider resolved to world space, with bounds and point containment.
pub const Placed = @import("shapes.zig").Placed;
pub const Manifold = @import("narrow.zig").Manifold;
/// The narrow phase on its own, for an app testing two shapes without a simulation.
pub const collide = @import("narrow.zig").collide;
/// Casts on their own: how far a shape (`cast`) or a point (`castPoint`) moves before meeting another,
/// for an app testing two shapes without a simulation. See `casts.zig`.
pub const Cast = @import("casts.zig").Cast;
pub const cast = @import("casts.zig").cast;
pub const castPoint = @import("casts.zig").castPoint;
pub const Simulation = @import("simulation.zig").Simulation;
pub const BodyHandle = @import("simulation.zig").BodyHandle;
/// The authored part of a body — an entity's `body` component. `Simulation.addFromDesc` makes it a body.
pub const BodyDesc = @import("BodyDesc.zig");
/// Which bodies a simulation's queries and casts may find (`engine.physics_parts.QueryFilter`). A body's
/// `layer` and `mask` are `engine.physics_parts.Layers`.
pub const QueryFilter = @import("simulation.zig").QueryFilter;
/// Tilemaps, collided: the `TilemapCollider` component and the merged static bodies a map's solid
/// cells make. See `tilemap/tilemap.zig`.
pub const tilemap = @import("tilemap/tilemap.zig");
/// What `Simulation.drawDebug` draws with: its colors, a normal's length, a circle's sides.
pub const DebugStyle = @import("debug_draw.zig").DebugStyle;
/// What the debug view draws through, which physics declares and whoever owns a renderer fills. See
/// `DebugDrawer.zig`.
pub const DebugDrawer = @import("DebugDrawer.zig");

test {
    _ = @import("shapes.zig");
    _ = @import("narrow.zig");
    _ = @import("casts.zig");
    _ = @import("broad.zig");
    _ = @import("simulation.zig");
    _ = @import("BodyDesc.zig");
    _ = @import("tilemap/tilemap.zig");
    _ = @import("debug_draw.zig");
    _ = @import("DebugDrawer.zig");
    _ = @import("dynamics_test.zig");
    _ = @import("invariants_test.zig");
    _ = @import("casts_test.zig");
    _ = @import("fixtures.zig");
}

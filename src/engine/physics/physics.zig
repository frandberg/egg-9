//! 2D physics: shapes, a world of bodies, the contacts between them, and the step that moves dynamic
//! bodies and slides kinematic ones. See `World`, and `src/engine/CLAUDE.md`'s `physics/` section for
//! the design.

pub const Collider = @import("shapes.zig").Collider;
pub const Shape = @import("shapes.zig").Shape;
/// A collider resolved to world space, with bounds and point containment.
pub const Placed = @import("shapes.zig").Placed;
pub const Manifold = @import("narrow.zig").Manifold;
/// The narrow phase on its own, for a caller testing two shapes without a world.
pub const collide = @import("narrow.zig").collide;
pub const World = @import("World.zig").World;
pub const BodyHandle = @import("World.zig").BodyHandle;
pub const Kind = @import("World.zig").Kind;
/// The authored part of a body — an entity's `body` component. `World.addFromDesc` makes it a body.
pub const BodyDesc = @import("BodyDesc.zig");
/// Collision layers as bits: a body's `layer` and `mask`. See `Layers.zig`.
pub const Layers = @import("Layers.zig");
/// Tilemaps, collided: the `TilemapCollider` component and the merged static bodies a map's solid
/// cells make. See `tilemap/tilemap.zig`.
pub const tilemap = @import("tilemap/tilemap.zig");
/// What `World.debugDraw` draws with: its colours, a normal's length, a circle's sides.
pub const DebugStyle = @import("debug_draw.zig").DebugStyle;

test {
    _ = @import("shapes.zig");
    _ = @import("narrow.zig");
    _ = @import("broad.zig");
    _ = @import("World.zig");
    _ = @import("BodyDesc.zig");
    _ = @import("tilemap/tilemap.zig");
    _ = @import("tilemap/TilemapCollider.zig");
    _ = @import("debug_draw.zig");
    _ = @import("Layers.zig");
    _ = @import("dynamics_test.zig");
    _ = @import("invariants_test.zig");
}

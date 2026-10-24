//! Tilemaps, collided: `TilemapCollider`, the component, and the static bodies a map's solid cells
//! make — physics' half of a tilemap. What draws one is the renderer's `renderer2d.tilemap.Tilemap`,
//! a component of its own on the same entity.
//!
//! - `mergeSolidCells` merges solid cells into rectangles that cover them **exactly** — greedy: the
//!   widest run along a row, extended down while the rows below match. Not minimal, but exact,
//!   deterministic, and one rectangle for a flat floor however long it is, so a sliding body meets no
//!   seam between tiles. Only cells that collide alike merge, and only where their colliders meet: a
//!   plank row is one box, two stacked plank rows are two.
//! - `describeBodies` describes one static box per rectangle, inset as its tiles are; `addBodies`
//!   adds them to a simulation, on the map's grid.

/// The component: which map's solid cells collide, and how.
pub const TilemapCollider = @import("TilemapCollider.zig");
/// Tilemap colliders' bodies kept together, each reached by a handle. See `TilemapColliderSet.zig`.
pub const TilemapColliderSet = @import("TilemapColliderSet.zig");

const colliding = @import("bodies.zig");
pub const CellRect = colliding.CellRect;
pub const mergeSolidCells = colliding.mergeSolidCells;
pub const TileBody = colliding.TileBody;
pub const describeBodies = colliding.describeBodies;
pub const addBodies = colliding.addBodies;

test {
    _ = @import("TilemapCollider.zig");
    _ = @import("bodies.zig");
    _ = @import("TilemapColliderSet.zig");
}

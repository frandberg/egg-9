//! Tilemaps, collided: `TilemapCollider`, the component, and the static bodies a map's solid cells
//! make — physics' half of a tilemap. What draws one is the renderer's (`renderer2d/tilemap/`), a
//! component of its own on the same entity: a component two systems consume is two components (root
//! `CLAUDE.md`, Structure), sharing the map and its grid from below — the `tilemap` asset, `math.Grid`.
//!
//! What every tiled game writes, and gets wrong in a way that fails quietly: a body per tile puts a
//! seam between every pair of tiles for a sliding body to catch on. So:
//!
//! - `solidRects` merges solid cells into as few rectangles as cover them **exactly** — greedy: the
//!   widest run along a row, extended down while the rows below match. Not minimal (that is NP-hard in
//!   general), but exact, deterministic, and one rectangle for a flat floor however long it is. Only
//!   cells that collide alike merge, and only where their colliders meet: a plank row is one box, two
//!   stacked plank rows are two.
//! - `bodies` describes one static box per rectangle, inset as its tiles are; `addBodies` adds them to
//!   a world, on the map's grid.
//!
//! Merged colliders remove seams at the source; the narrow phase's internal-face culling still covers
//! seams between *separate* bodies, such as two tilemaps side by side.

/// The component: which map's solid cells collide, and how.
pub const TilemapCollider = @import("TilemapCollider.zig");

const colliding = @import("bodies.zig");
pub const CellRect = colliding.CellRect;
pub const solidRects = colliding.solidRects;
pub const TileBody = colliding.TileBody;
pub const bodies = colliding.bodies;
pub const addBodies = colliding.addBodies;

test {
    _ = @import("TilemapCollider.zig");
    _ = @import("bodies.zig");
}

//! Tilemaps, drawn: `Tilemap`, the component, and the quads a map's cells make. What collides is
//! physics' own component on the same entity (`physics2d.tilemap.TilemapCollider`); both read the map
//! from the `tilemap` asset and place it by a `math.Grid`.
//!
//! `buildQuads` resolves each palette entry once and places a copy per cell, behind whatever stands
//! at the map's depth (`backdrop_sort_order`). The renderer keeps a map's quads itself
//! (`Renderer2D.addTilemap`); built here, they are live data to hand to `Renderer2D.draw` each frame.
//!
//! Cell `(x, y)` is column `x` of row `y`, row 0 at the top — the file's order — placed by the map's
//! grid: an entity's is its world placement and the map's `cell_size`, whose scale stretches the grid
//! and its tiles alike, and a negative one mirrors the map.

/// The component: which map an entity draws.
pub const Tilemap = @import("Tilemap.zig");

const quads = @import("quads.zig");
pub const backdrop_sort_order = quads.backdrop_sort_order;
pub const buildQuads = quads.buildQuads;
pub const listMapAssets = quads.listMapAssets;
pub const BuildError = quads.BuildError;

test {
    _ = @import("Tilemap.zig");
    _ = @import("quads.zig");
    _ = @import("TilemapSet.zig");
}

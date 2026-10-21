//! Tilemaps, drawn: `Tilemap`, the component, and the quads a map's cells make — the renderer's half of
//! a tilemap. What collides is physics' (`physics/tilemap/`), a component of its own on the same
//! entity: a component two systems consume is two components (root `CLAUDE.md`, Structure), sharing
//! the map and its grid from below — the `tilemap` asset, `math.Grid`.
//!
//! What every tiled game writes, and gets wrong in a way that fails quietly: a quad per tile resolved
//! by name per cell repeats one atlas lookup hundreds of times. So `buildQuads` resolves each palette
//! entry once and places a copy per cell, behind whatever stands at the map's depth
//! (`backdrop_sort_order`).
//!
//! Cell `(x, y)` is column `x` of row `y`, row 0 at the top — the file's order — placed by the map's
//! grid (`math.Grid`): an entity's is `entities.WorldTransform.grid(map.cell_size)`, whose scale stretches the
//! grid and its tiles alike, and a negative one mirrors the map.

/// The component: which map an entity draws.
pub const Tilemap = @import("Tilemap.zig");

const quads = @import("quads.zig");
pub const backdrop_sort_order = quads.backdrop_sort_order;
pub const buildQuads = quads.buildQuads;

test {
    _ = @import("Tilemap.zig");
    _ = @import("quads.zig");
}

//! The engine's standard tilemap component: a grid of tiles from a `tilemap` asset, placed by the
//! entity's `scene.Transform` — which puts the centre of the top-left cell, and gives the map its
//! depth and rotation.
//!
//! A ground of many tiles is **one entity** with this component, not an entity per tile: one thing to
//! select, move and delete, and one place the tiles live (the asset, which an editor's tile brush
//! writes). `engine.tilemap` turns it into quads and bodies.

const asset = @import("asset");
const Layers = @import("../physics/Layers.zig");

map: asset.TilemapHandle,
/// World units per cell. Authored here rather than in the asset because scale is the game's choice,
/// not the tile data's — the same map could be drawn at two scales.
cell_size: f32 = 1,
/// The physics layer and mask of the bodies made for its solid tiles.
layer: Layers = .{ .bits = 1 },
mask: Layers = .all,
/// Friction of its solid tiles; see `physics.Collider.friction`.
friction: f32 = 0.6,

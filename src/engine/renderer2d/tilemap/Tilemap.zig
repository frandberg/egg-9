//! The engine's standard tilemap component, as drawn: which `tilemap` asset an authored entity shows,
//! placed by the entity's world placement (`entities.WorldTransform`) — which puts the centre of the
//! top-left cell, and gives the map its depth and rotation. A cell's size is the map's own
//! (`cell_size` in the asset).
//!
//! A ground of many tiles is **one entity** with this component, not an entity per tile; its cells
//! live in the asset. `renderer2d.tilemap.buildQuads` turns it into quads.
//!
//! What its solid cells collide with is physics' own component, `physics.tilemap.TilemapCollider`,
//! naming the same map on the same entity. An entity may have either alone — scenery that draws and
//! nothing collides with, or an invisible wall of tiles.

const asset = @import("asset");

map: asset.TilemapHandle,

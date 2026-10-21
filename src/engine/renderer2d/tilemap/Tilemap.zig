//! The engine's standard tilemap component, as drawn: which `tilemap` asset an authored entity shows,
//! placed by the entity's world placement (`entities.WorldTransform`) — which puts the centre of the
//! top-left cell, and gives the map its depth and rotation. A cell's size is the map's own
//! (`cell_size` in the asset).
//!
//! A ground of many tiles is **one entity** with this component, not an entity per tile: one thing to
//! select, move and delete, and one place the tiles live (the asset, which an editor's tile brush
//! writes). `renderer2d.tilemap.buildQuads` turns it into quads.
//!
//! **The renderer's half of a tilemap.** What its solid cells collide with is physics' own component,
//! `physics.tilemap.TilemapCollider`, naming the same map on the same entity: a component two systems
//! consume is two components (root `CLAUDE.md`, Structure). It was one, holding the collision layers
//! and friction beside the map, which made the renderer's component carry physics' data. An entity may
//! have either alone — scenery that draws and nothing collides with, or an invisible wall of tiles.

const asset = @import("asset");

map: asset.TilemapHandle,

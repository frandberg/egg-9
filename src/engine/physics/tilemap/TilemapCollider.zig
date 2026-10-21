//! The engine's standard tilemap collision component: which `tilemap` asset's solid cells an authored
//! entity collides as, and how. Placed by the entity's world placement (`entities.WorldTransform`), as
//! the drawn map is; which cells are solid, one-way or inset is the map's own (its palette).
//!
//! **Physics' half of a tilemap**, beside the renderer's `renderer2d.tilemap.Tilemap` on the same
//! entity — a component two systems consume is two components (root `CLAUDE.md`, Structure). The two
//! name one map as a rule, which an editor sets together; they may differ, as a body's collider and a
//! sprite's art do, and a simplified collision map is a technique of its own.

const asset = @import("asset");
const Layers = @import("../Layers.zig");

map: asset.TilemapHandle,
/// The physics layer and mask of the bodies made for its solid tiles.
layer: Layers = .{ .bits = 1 },
mask: Layers = .all,
/// Friction of its solid tiles; see `physics.Collider.friction`.
friction: f32 = 0.6,

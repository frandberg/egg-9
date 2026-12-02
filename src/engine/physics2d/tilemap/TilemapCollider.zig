//! The engine's standard tilemap collision component: which `tilemap` asset's solid cells an authored
//! entity collides as, and how. Placed by the entity's world placement (`scene.Hierarchy.world`), as
//! the drawn map is; which cells are solid, one-way or inset is the map's own (its palette).
//!
//! **Physics' half of a tilemap**, beside the renderer's `renderer2d.tilemap.Tilemap` on the same
//! entity. The two usually name one map; they may differ, as a body's collider and a sprite's art do —
//! a simplified collision map behind a detailed drawn one.

const std = @import("std");
const asset = @import("asset");
const Layers = @import("../../physics_parts/Layers.zig");

map: asset.TilemapHandle,
/// The physics layer and mask of the bodies made for its solid tiles.
layer: Layers = .{ .bits = 1 },
mask: Layers = .all,
/// Friction of its solid tiles; see `physics2d.Collider.friction`.
friction: f32 = 0.6,

/// What colliding as this map loads, appended to `handles`: its map (`scene2d.findAssets`).
pub fn listAssets(self: @This(), allocator: std.mem.Allocator, handles: *std.ArrayList(asset.Handle)) std.mem.Allocator.Error!void {
    try handles.append(allocator, .{ .tilemap = self.map });
}

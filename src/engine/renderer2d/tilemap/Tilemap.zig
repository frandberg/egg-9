//! The engine's standard tilemap component, as drawn: which `tilemap` asset an authored entity shows,
//! placed by the entity's world placement (`scene.Hierarchy.world`) — which puts the centre of the
//! top-left cell, and gives the map its depth and rotation. A cell's size is the map's own
//! (`cell_size` in the asset).
//!
//! A ground of many tiles is **one entity** with this component, not an entity per tile; its cells
//! live in the asset. `renderer2d.tilemap.buildQuads` turns it into quads.
//!
//! What its solid cells collide with is physics' own component, `physics2d.tilemap.TilemapCollider`,
//! naming the same map on the same entity. An entity may have either alone — scenery that draws and
//! nothing collides with, or an invisible wall of tiles.

const std = @import("std");
const asset = @import("asset");

map: asset.TilemapHandle,

/// What drawing this map loads first, appended to `handles`: its map. The atlas the map names is
/// known once the map is read (`tilemap.listMapAssets`); `scene2d.findAssets`.
pub fn listAssets(self: @This(), allocator: std.mem.Allocator, handles: *std.ArrayList(asset.Handle)) std.mem.Allocator.Error!void {
    try handles.append(allocator, .{ .tilemap = self.map });
}

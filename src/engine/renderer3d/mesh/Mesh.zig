//! A mesh drawn at its entity: a `mesh` asset — its submeshes, each in one of its materials — placed by
//! its entity's world placement (`Renderer3D.addMesh`).

const std = @import("std");
const asset = @import("asset");
const DetailMap = @import("DetailMap.zig");

const Mesh = @This();

mesh: asset.MeshHandle,
/// Whether it shadows what is behind it from a directional light that casts shadows.
cast_shadows: bool = true,
/// Detail laid over its surface up close, finer than its own textures (`DetailMap`). `null` for none.
detail_map: ?DetailMap = null,

/// What drawing this mesh loads, appended to `handles`: its mesh and its detail map's textures
/// (`scene3d.findAssets`).
pub fn listAssets(self: Mesh, allocator: std.mem.Allocator, handles: *std.ArrayList(asset.Handle)) std.mem.Allocator.Error!void {
    try handles.append(allocator, .{ .mesh = self.mesh });
    if (self.detail_map) |detail_map| try detail_map.listAssets(allocator, handles);
}

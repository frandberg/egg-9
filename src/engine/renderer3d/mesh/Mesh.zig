//! A mesh drawn at its entity: a `mesh` asset — its submeshes, each in one of its materials — placed by
//! its entity's world placement (`Renderer3D.addMesh`).

const std = @import("std");
const asset = @import("asset");

const Mesh = @This();

mesh: asset.MeshHandle,
/// Whether it shadows what is behind it from a directional light that casts shadows.
cast_shadows: bool = true,

/// What drawing this mesh loads, appended to `handles`: its mesh (`scene3d.findAssets`).
pub fn listAssets(self: Mesh, allocator: std.mem.Allocator, handles: *std.ArrayList(asset.Handle)) std.mem.Allocator.Error!void {
    try handles.append(allocator, .{ .mesh = self.mesh });
}

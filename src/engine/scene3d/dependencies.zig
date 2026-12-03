//! What a 3D scene needs loaded to be spawned: each mesh its entities draw and each collision mesh their
//! bodies collide as (`scene.dependencies`), and the 3D components that load nothing.

const std = @import("std");
const asset = @import("asset");
const scene = @import("scene3d.zig");
const dependencies = @import("../scene/dependencies.zig");

const Scene3D = scene.Scene3D;

/// The components no spawned entity loads anything for: placed, tagged, lit or looked through as they
/// are.
const names_none = [_]Scene3D.Component{ .tag, .parent, .transform, .light, .camera };

comptime {
    dependencies.checkListed(Scene3D, &names_none);
}

/// Every asset `of` names that spawning it loads, appended to `handles` — each mesh and collision mesh —
/// perhaps more than once.
pub fn findAssets(allocator: std.mem.Allocator, of: *const Scene3D, handles: *std.ArrayList(asset.Handle)) std.mem.Allocator.Error!void {
    return dependencies.findAssets(Scene3D, &names_none, allocator, of, handles);
}

test "a 3D scene's assets are its meshes and its bodies' collision meshes, and nothing of what names none" {
    var level: Scene3D = .init(std.testing.allocator);
    defer level.deinit();
    const crate: asset.MeshHandle = .fromInt(0x00000000_0000_4000_8000_0000000000e1);
    const ground: asset.CollisionMeshHandle = .fromInt(0x00000000_0000_4000_8000_0000000000e2);
    try level.put(.fromInt(0x00000000_0000_4000_8000_000000000001), .{ .mesh = .{ .mesh = crate }, .light = .{}, .camera = .{} });
    try level.put(.fromInt(0x00000000_0000_4000_8000_000000000002), .{ .mesh = .{ .mesh = crate }, .body = .{ .collider = .{ .shape = .{ .box = .{} } } } });
    try level.put(.fromInt(0x00000000_0000_4000_8000_000000000003), .{ .body = .{ .collider = .{ .shape = .{ .mesh = .{ .mesh = ground } } } } });
    var handles: std.ArrayList(asset.Handle) = .empty;
    defer handles.deinit(std.testing.allocator);
    try findAssets(std.testing.allocator, &level, &handles);
    try std.testing.expectEqual(@as(usize, 3), handles.items.len);
    try std.testing.expectEqual(asset.Handle{ .mesh = crate }, handles.items[0]);
    try std.testing.expectEqual(asset.Handle{ .mesh = crate }, handles.items[1]);
    try std.testing.expectEqual(asset.Handle{ .collision_mesh = ground }, handles.items[2]);
}

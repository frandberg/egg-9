//! A 3D scene drawn as authored, for the edit view: each mesh and each light drawn for the frame
//! through the view's renderer (`Renderer3D.drawMesh`, `drawLight`), each where its hierarchy places it.
//! Nothing is kept of what was drawn: the scene is the single source of truth, redrawn every frame, so
//! an edit is on screen the frame it is made. A mesh that cannot be drawn — not built yet, its file
//! broken — is kept refused until its entity names another or the assets reload (`forgetBuilt`), so its
//! failure is said once rather than every frame.

const std = @import("std");
const engine = @import("egg-9");
const overlays = @import("overlays.zig");

const math = engine.math;
const Renderer3D = engine.renderer3d.Renderer3D;
const Scene3D = engine.scene3d.Scene3D;
const Hierarchy = engine.scene.Hierarchy(Scene3D);
const EntityUuid = engine.asset.EntityUuid;

const SceneDrawing3D = @This();

allocator: std.mem.Allocator,
/// Each entity whose mesh could not be drawn, with the mesh it named and why.
refused: std.AutoArrayHashMapUnmanaged(EntityUuid, Refused) = .empty,

const Refused = struct { mesh: engine.asset.MeshHandle, failure: Renderer3D.DrawMeshError };

/// A 3D scene as drawn: its entities, each where its hierarchy places it in the world.
pub const Drawn = struct {
    scene: *const Scene3D,
    hierarchy: *const Hierarchy,
};

pub fn init(allocator: std.mem.Allocator) SceneDrawing3D {
    return .{ .allocator = allocator };
}

pub fn deinit(self: *SceneDrawing3D) void {
    self.refused.deinit(self.allocator);
}

/// Every mesh of `of` drawn for the frame, loaded through `assets`, and — `lit` — every light: the
/// scene as its game draws it. A second sun is not drawn: the renderer shades by one, and a save
/// refuses the scene and says why.
pub fn draw(self: *SceneDrawing3D, of: Drawn, assets: *engine.AssetSet, renderer: *Renderer3D, lit: bool) std.mem.Allocator.Error!void {
    // A refusal goes once its entity is gone or names another mesh.
    var index = self.refused.count();
    while (index > 0) {
        index -= 1;
        const uuid = self.refused.keys()[index];
        const mesh = of.scene.constGet(uuid, .mesh);
        if (mesh == null or !mesh.?.mesh.eql(self.refused.values()[index].mesh)) self.refused.swapRemoveAt(index);
    }
    var meshes = of.scene.constQuery(&.{.mesh});
    while (meshes.next()) |item| {
        if (self.refused.contains(item.uuid)) continue;
        renderer.drawMesh(assets, item.mesh.*, of.hierarchy.world(item.uuid).mat4()) catch |err| switch (err) {
            error.OutOfMemory => |e| return e,
            else => try self.refused.put(self.allocator, item.uuid, .{ .mesh = item.mesh.mesh, .failure = err }),
        };
    }
    if (!lit) return;
    var lights = of.scene.constQuery(&.{.light});
    while (lights.next()) |item| renderer.drawLight(item.light.*, of.hierarchy.world(item.uuid).mat4()) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        error.SecondDirectionalLight => {},
    };
}

/// Why `uuid`'s mesh draws nothing, if it does not.
pub fn findFailure(self: *const SceneDrawing3D, uuid: EntityUuid) ?Renderer3D.DrawMeshError {
    return if (self.refused.get(uuid)) |refused| refused.failure else null;
}

/// Every refusal forgotten — the assets reloaded — so each mesh is tried again.
pub fn forgetBuilt(self: *SceneDrawing3D) void {
    self.refused.clearRetainingCapacity();
}

/// The corners of what `uuid` draws, where it is drawn: its mesh's bounds placed as the mesh is, in
/// `overlays.placeBox`'s order; a box half a unit across round its position for an entity with no mesh
/// drawn — a light, a camera, an empty — so it can be framed and seen too.
pub fn measureCorners(of: Drawn, assets: *const engine.AssetSet, uuid: EntityUuid) [8]math.Vec3f {
    const world = of.hierarchy.world(uuid);
    if (of.scene.constGet(uuid, .mesh)) |mesh| if (assets.mesh(mesh.mesh)) |loaded| {
        const bounds = loaded.layout.bounds;
        return overlays.placeBox(.{
            .min = .{ .x = bounds.min[0], .y = bounds.min[1], .z = bounds.min[2] },
            .max = .{ .x = bounds.max[0], .y = bounds.max[1], .z = bounds.max[2] },
        }, world.mat4());
    };
    const p = world.position;
    return overlays.placeBox(.{
        .min = .{ .x = p.x - 0.25, .y = p.y - 0.25, .z = p.z - 0.25 },
        .max = .{ .x = p.x + 0.25, .y = p.y + 0.25, .z = p.z + 0.25 },
    }, math.Matrix.identity(4, f32));
}

/// The box in the world round `corners`.
pub fn boxAround(corners: []const math.Vec3f) math.AABB3f {
    var box: math.AABB3f = .{ .min = corners[0], .max = corners[0] };
    for (corners[1..]) |corner| {
        box.min = .{ .x = @min(box.min.x, corner.x), .y = @min(box.min.y, corner.y), .z = @min(box.min.z, corner.z) };
        box.max = .{ .x = @max(box.max.x, corner.x), .y = @max(box.max.y, corner.y), .z = @max(box.max.z, corner.z) };
    }
    return box;
}

test "the box round a set of corners holds each, and touches the extremes" {
    const box = boxAround(&.{ .{ .x = 1, .y = -2, .z = 3 }, .{ .x = -4, .y = 5, .z = 0 }, .{ .x = 2, .y = 0, .z = -1 } });
    try std.testing.expectEqual(math.Vec3f{ .x = -4, .y = -2, .z = -1 }, box.min);
    try std.testing.expectEqual(math.Vec3f{ .x = 2, .y = 5, .z = 3 }, box.max);
}

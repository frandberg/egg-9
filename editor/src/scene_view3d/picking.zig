//! What a click in the 3D view picks: the light, camera or source whose handle is under the cursor — each is a
//! point, which nothing else would let a click reach — else the mesh whose triangles the ray through the
//! cursor meets nearest the eye (`MeshTriangles`), so a ground does not swallow a click beside what
//! stands on it, as its box would, and a stretched or turned mesh is picked where it is drawn.

const std = @import("std");
const engine = @import("egg-9");
const MeshTriangles = @import("MeshTriangles.zig");
const SceneDrawing3D = @import("SceneDrawing3D.zig");

const math = engine.math;
const EntityUuid = engine.asset.EntityUuid;

/// The entity under `pixel`, on a target of `size` seen through `camera`: a light's, a camera's or a source's handle
/// within `handle_radius` pixels of it — the nearest the eye of those — first, else the mesh nearest
/// the eye whose triangles the ray through `pixel` meets, its triangles loaded through `assets`; `null`
/// over nothing.
pub fn pick(of: SceneDrawing3D.Drawn, triangles: *MeshTriangles, assets: engine.Assets, camera: engine.camera.Camera, size: math.Size2Du, pixel: math.Vec2f, handle_radius: f32) std.mem.Allocator.Error!?EntityUuid {
    const eye = camera.transform();
    var handle: ?struct { uuid: EntityUuid, depth: f32 } = null;
    inline for (.{ .light, .camera, .source }) |component| {
        var held = of.scene.constQuery(&.{component});
        while (held.next()) |item| {
            const position = of.hierarchy.world(item.uuid).position;
            const at = camera.projectToPixel(position, size) orelse continue;
            if (math.Vector.length(math.Vector.sub(at, pixel)) > handle_radius) continue;
            const depth = math.Vector.dot(math.Vector.sub(position, eye.position), eye.forward());
            if (handle == null or depth < handle.?.depth) handle = .{ .uuid = item.uuid, .depth = depth };
        }
    }
    if (handle) |found| return found.uuid;

    return if (try findNearestMesh(of, triangles, assets, camera.pixelToRay(pixel, size))) |hit| hit.uuid else null;
}

/// Where a ray first meets a mesh: which, and how far along the ray.
pub const Hit = struct { uuid: EntityUuid, t: f32 };

/// The mesh of `of` whose triangles `ray` meets nearest its origin, their triangles loaded through
/// `assets`; `null` when it meets none.
pub fn findNearestMesh(of: SceneDrawing3D.Drawn, triangles: *MeshTriangles, assets: engine.Assets, ray: math.Ray3f) std.mem.Allocator.Error!?Hit {
    var nearest: ?Hit = null;
    var meshes = of.scene.constQuery(&.{.mesh});
    while (meshes.next()) |item| {
        const mesh = (try triangles.find(assets, item.mesh.mesh)) orelse continue;
        // The ray carried into the mesh's own space, its direction with it, so a `t` there is a `t` along
        // the ray in the world.
        const inverse = of.hierarchy.world(item.uuid).inverseMat4();
        const local: math.Ray3f = .{ .origin = carry(inverse, ray.origin, 1), .direction = carry(inverse, ray.direction, 0) };
        const t = mesh.castRay(local) orelse continue;
        if (nearest == null or t < nearest.?.t) nearest = .{ .uuid = item.uuid, .t = t };
    }
    return nearest;
}

/// Where something dropped along `ray` lands: on the nearest mesh the ray meets, so a crate dropped on
/// a table stands on it; else on the ground, y = 0, ahead; else — looking up, or along the ground — ten
/// units along the view.
pub fn findDropPoint(of: SceneDrawing3D.Drawn, triangles: *MeshTriangles, assets: engine.Assets, ray: math.Ray3f) std.mem.Allocator.Error!math.Vec3f {
    if (try findNearestMesh(of, triangles, assets, ray)) |hit| return ray.pointAt(hit.t);
    if (ray.direction.y != 0) {
        const t = -ray.origin.y / ray.direction.y;
        if (t > 0) return ray.pointAt(t);
    }
    return ray.pointAt(10);
}

/// `v` carried by `m`: as a point with `w` 1, as a direction with `w` 0.
fn carry(m: math.Mat4f, v: math.Vec3f, w: f32) math.Vec3f {
    const out = m[0] * @as(@Vector(4, f32), @splat(v.x)) + m[1] * @as(@Vector(4, f32), @splat(v.y)) + m[2] * @as(@Vector(4, f32), @splat(v.z)) + m[3] * @as(@Vector(4, f32), @splat(w));
    return .{ .x = out[0], .y = out[1], .z = out[2] };
}

/// Every entity whose box's center — projected through `camera` — lies in the pixel box between `a` and
/// `b`, on a target of `size`: what a drag in the view selects. Caller owns the slice.
pub fn findInBox(allocator: std.mem.Allocator, of: SceneDrawing3D.Drawn, assets: *const engine.AssetSet, camera: engine.camera.Camera, size: math.Size2Du, a: math.Vec2f, b: math.Vec2f) std.mem.Allocator.Error![]EntityUuid {
    const box = math.AABB2f.empty.extend(a).extend(b);
    var found: std.ArrayList(EntityUuid) = .empty;
    errdefer found.deinit(allocator);
    for (of.scene.uuids()) |uuid| {
        const corners = SceneDrawing3D.measureCorners(of, assets, uuid);
        const around = SceneDrawing3D.boxAround(&corners);
        const center: math.Vec3f = .{ .x = (around.min.x + around.max.x) / 2, .y = (around.min.y + around.max.y) / 2, .z = (around.min.z + around.max.z) / 2 };
        const at = camera.projectToPixel(center, size) orelse continue;
        if (box.contains(at)) try found.append(allocator, uuid);
    }
    return found.toOwnedSlice(allocator);
}

const testing = std.testing;
const Scene3D = engine.scene3d.Scene3D;
const Hierarchy = engine.scene.Hierarchy(Scene3D);

fn uuidOf(n: u8) EntityUuid {
    return .fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

const quad_mesh = MeshTriangles.testing.quad;
const triangle_mesh = MeshTriangles.testing.triangle;
const unbuilt_mesh: engine.asset.MeshHandle = .fromInt(0x00000000_0000_4000_8000_0000000000a3);

/// A scene picked at once from one fixture: a ground — the quad laid flat, 20 a side — a triangle
/// standing on it at the origin, facing the camera, a quad 2 behind it, a light, and a source.
const Fixture = struct {
    served: MeshTriangles.testing.Served,
    scene: Scene3D,
    hierarchy: Hierarchy,
    triangles: MeshTriangles,
    /// From 10 back and 1 up, looking along +z: the origin a little below the target's center.
    camera: engine.camera.Camera,
    const size: math.Size2Du = .{ .width = 400, .height = 400 };

    fn init(self: *Fixture) !void {
        self.served = .{};
        self.scene = .init(testing.allocator);
        errdefer self.scene.deinit();
        // Laid flat: a quarter turn about +x takes its +y to +z.
        try self.scene.put(uuidOf(1), .{ .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = .fromAxisAngle(.{ .x = 1, .y = 0, .z = 0 }, std.math.pi / 2.0), .scale = .{ .x = 20, .y = 20, .z = 1 } }, .mesh = .{ .mesh = quad_mesh } });
        try self.scene.put(uuidOf(2), .{ .transform = .{ .position = .{ .x = 0, .y = 0, .z = 0 } }, .mesh = .{ .mesh = triangle_mesh } });
        try self.scene.put(uuidOf(3), .{ .transform = .{ .position = .{ .x = 0, .y = 0.5, .z = 2 } }, .mesh = .{ .mesh = quad_mesh } });
        try self.scene.put(uuidOf(4), .{ .transform = .{ .position = .{ .x = -3, .y = 2, .z = 0 } }, .light = .{} });
        // Under a parent: picked where its hierarchy places it, (3, 2, 0).
        try self.scene.put(uuidOf(6), .{ .transform = .{ .position = .{ .x = 2, .y = 2, .z = 0 } } });
        try self.scene.put(uuidOf(5), .{ .parent = uuidOf(6), .transform = .{ .position = .{ .x = 1, .y = 0, .z = 0 } }, .source = .{ .sound = .fromInt(0x00000000_0000_4000_8000_0000000000c1) } });
        self.hierarchy = try .build(testing.allocator, &self.scene, .fail);
        self.triangles = .init(testing.allocator);
        self.camera = .{ .perspective = .init(.{ .projection = .{ .fov_y = std.math.pi / 2.0 }, .transform = .{ .position = .{ .x = 0, .y = 1, .z = -10 } } }) };
    }

    fn deinit(self: *Fixture) void {
        self.triangles.deinit();
        self.hierarchy.deinit();
        self.scene.deinit();
    }

    /// The pixel a world point is seen at.
    fn pixelOf(self: *const Fixture, point: math.Vec3f) math.Vec2f {
        return self.camera.projectToPixel(point, size).?;
    }

    fn pickAt(self: *Fixture, pixel: math.Vec2f) !?EntityUuid {
        return pick(.{ .scene = &self.scene, .hierarchy = &self.hierarchy }, &self.triangles, self.served.assets(), self.camera, size, pixel, 7);
    }
};

test "a click on a mesh picks it by its triangles, nearest the eye; beside it, what is behind" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    // On the triangle, in front of the quad behind it.
    try testing.expect((try fixture.pickAt(fixture.pixelOf(.{ .x = 0.2, .y = 0.2, .z = 0 }))).?.eql(uuidOf(2)));
    // In the triangle's box but past its long edge: the quad behind it, not the triangle by its box.
    try testing.expect((try fixture.pickAt(fixture.pixelOf(.{ .x = 0.3, .y = 0.9, .z = 0 }))).?.eql(uuidOf(3)));
    // Beside both, low: the ground.
    try testing.expect((try fixture.pickAt(fixture.pixelOf(.{ .x = 4, .y = 0, .z = 1 }))).?.eql(uuidOf(1)));
    // Above everything: nothing.
    try testing.expectEqual(@as(?EntityUuid, null), try fixture.pickAt(fixture.pixelOf(.{ .x = 4, .y = 8, .z = 1 })));
}

test "a stretched and turned mesh is picked where it is drawn" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    // The quad behind, stretched four times along x and turned a quarter about +z: it now reaches 2 up
    // and down, a quarter wide.
    fixture.scene.get(uuidOf(3), .transform).?.* = .{ .position = .{ .x = 3, .y = 3, .z = 2 }, .rotation = .fromAxisAngle(.{ .x = 0, .y = 0, .z = 1 }, std.math.pi / 2.0), .scale = .{ .x = 4, .y = 1, .z = 1 } };
    fixture.hierarchy.deinit();
    fixture.hierarchy = try .build(testing.allocator, &fixture.scene, .fail);
    try testing.expect((try fixture.pickAt(fixture.pixelOf(.{ .x = 3, .y = 4.8, .z = 2 }))).?.eql(uuidOf(3)));
    // Where it would be unturned: nothing of it.
    try testing.expect(!((try fixture.pickAt(fixture.pixelOf(.{ .x = 4.8, .y = 3, .z = 2 }))) orelse uuidOf(9)).eql(uuidOf(3)));
}

test "a light's handle is picked over the mesh behind it, and a mesh not built is passed over" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    // The light at (-3, 2, 0), in front of the ground seen past it: its handle wins within its radius.
    const at = fixture.pixelOf(.{ .x = -3, .y = 2, .z = 0 });
    try testing.expect((try fixture.pickAt(.{ .x = at.x + 5, .y = at.y })).?.eql(uuidOf(4)));
    try testing.expect(!((try fixture.pickAt(.{ .x = at.x + 9, .y = at.y })) orelse uuidOf(9)).eql(uuidOf(4)));
    // The triangle names a mesh the assets lack: a click on it picks the quad behind, saying so once.
    fixture.scene.get(uuidOf(2), .mesh).?.mesh = unbuilt_mesh;
    const level = testing.log_level;
    testing.log_level = .err;
    defer testing.log_level = level;
    try testing.expect((try fixture.pickAt(fixture.pixelOf(.{ .x = 0.2, .y = 0.2, .z = 0 }))).?.eql(uuidOf(3)));
}

test "a source's handle is picked where its hierarchy places it, over the mesh behind it" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const at = fixture.pixelOf(.{ .x = 3, .y = 2, .z = 0 });
    try testing.expect((try fixture.pickAt(.{ .x = at.x, .y = at.y + 5 })).?.eql(uuidOf(5)));
    try testing.expect(!((try fixture.pickAt(.{ .x = at.x, .y = at.y + 9 })) orelse uuidOf(9)).eql(uuidOf(5)));
    // Not where its own transform alone would put it, at (1, 0, 0) — on the ground in front of the eye.
    try testing.expect(!((try fixture.pickAt(fixture.pixelOf(.{ .x = 1, .y = 0, .z = 0 }))) orelse uuidOf(9)).eql(uuidOf(5)));
}

test "a drop lands on the mesh the ray meets, else on the ground ahead, else ten along the view" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const of: SceneDrawing3D.Drawn = .{ .scene = &fixture.scene, .hierarchy = &fixture.hierarchy };
    // Through the triangle standing at the origin: on its face, at z 0.
    const on_triangle = try findDropPoint(of, &fixture.triangles, fixture.served.assets(), fixture.camera.pixelToRay(fixture.pixelOf(.{ .x = 0.2, .y = 0.3, .z = 0 }), Fixture.size));
    try testing.expectApproxEqAbs(@as(f32, 0), on_triangle.z, 1e-4);
    try testing.expectApproxEqAbs(@as(f32, 0.3), on_triangle.y, 1e-4);
    // With nothing to meet but the ground: on it, where the ray reaches y 0.
    _ = fixture.scene.destroy(uuidOf(1));
    fixture.hierarchy.deinit();
    fixture.hierarchy = try .build(testing.allocator, &fixture.scene, .fail);
    const ray = fixture.camera.pixelToRay(fixture.pixelOf(.{ .x = 6, .y = 0, .z = 4 }), Fixture.size);
    const on_ground = try findDropPoint(of, &fixture.triangles, fixture.served.assets(), ray);
    try testing.expectApproxEqAbs(@as(f32, 0), on_ground.y, 1e-4);
    try testing.expectApproxEqAbs(@as(f32, 6), on_ground.x, 1e-3);
    try testing.expectApproxEqAbs(@as(f32, 4), on_ground.z, 1e-3);
    // Looking up past everything: ten along the view.
    const up = fixture.camera.pixelToRay(.{ .x = 200, .y = 0 }, Fixture.size);
    try testing.expectEqual(up.pointAt(10), try findDropPoint(of, &fixture.triangles, fixture.served.assets(), up));
}

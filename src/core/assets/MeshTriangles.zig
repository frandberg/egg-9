//! A mesh's surface in memory, as `Assets.meshTriangles` hands it back: each vertex's position and each
//! submesh's full level of triangles, with the boxes round them, in the mesh's own space — read from the
//! buffer its device copy is made from, for a question asked of the surface on the CPU, such as which
//! triangle a ray meets.

const std = @import("std");
const math = @import("math");

const MeshTriangles = @This();

positions: []const math.Vec3f,
/// Three a triangle, each naming a position.
indices: []const u32,
submeshes: []const Submesh,
bounds: math.AABB3f,

/// A submesh's full level: its run of `indices`, and the box round it.
pub const Submesh = struct {
    first_index: u32,
    index_count: u32,
    bounds: math.AABB3f,
};

/// Where `ray`, in the mesh's own space, first meets one of its triangles, from either side, as the
/// ray's `t`; `null` when it meets none. A submesh whose box the ray misses, or enters past a hit already
/// found, is not looked into.
pub fn castRay(self: MeshTriangles, ray: math.Ray3f) ?f32 {
    if (ray.intersectBox(self.bounds) == null) return null;
    var nearest: ?f32 = null;
    for (self.submeshes) |submesh| {
        const entry = ray.intersectBox(submesh.bounds) orelse continue;
        if (nearest) |found| if (entry > found) continue;
        var at = submesh.first_index;
        while (at + 3 <= submesh.first_index + submesh.index_count) : (at += 3) {
            const corners = self.indices[at..][0..3];
            const t = ray.intersectTriangle(self.positions[corners[0]], self.positions[corners[1]], self.positions[corners[2]]) orelse continue;
            if (nearest == null or t < nearest.?) nearest = t;
        }
    }
    return nearest;
}

const unit: math.AABB3f = .{ .min = .{ .x = 0, .y = 0, .z = -1 }, .max = .{ .x = 2, .y = 1, .z = 1 } };

test "a ray meets the nearest triangle it crosses, from either side, and none of a submesh it passes" {
    // Two triangles, one at z = 0 and one at z = 1 — the second its own submesh — each covering the
    // corner of the unit square at the origin.
    const triangles: MeshTriangles = .{
        .positions = &.{ .{ .x = 0, .y = 0, .z = 0 }, .{ .x = 1, .y = 0, .z = 0 }, .{ .x = 0, .y = 1, .z = 0 }, .{ .x = 0, .y = 0, .z = 1 }, .{ .x = 1, .y = 0, .z = 1 }, .{ .x = 0, .y = 1, .z = 1 } },
        .indices = &.{ 0, 1, 2, 3, 4, 5 },
        .submeshes = &.{ .{ .first_index = 0, .index_count = 3, .bounds = .{ .min = .{ .x = 0, .y = 0, .z = 0 }, .max = .{ .x = 1, .y = 1, .z = 0 } } }, .{ .first_index = 3, .index_count = 3, .bounds = .{ .min = .{ .x = 0, .y = 0, .z = 1 }, .max = .{ .x = 1, .y = 1, .z = 1 } } } },
        .bounds = unit,
    };
    // From in front, down -z: the one at z = 1 first, five units on.
    try std.testing.expectApproxEqAbs(@as(f32, 5), triangles.castRay(.{ .origin = .{ .x = 0.25, .y = 0.25, .z = 6 }, .direction = .{ .x = 0, .y = 0, .z = -1 } }).?, 1e-5);
    // From behind, up +z: the one at z = 0 first.
    try std.testing.expectApproxEqAbs(@as(f32, 2), triangles.castRay(.{ .origin = .{ .x = 0.25, .y = 0.25, .z = -2 }, .direction = .{ .x = 0, .y = 0, .z = 1 } }).?, 1e-5);
    // Through the empty half of the square, beside both.
    try std.testing.expectEqual(@as(?f32, null), triangles.castRay(.{ .origin = .{ .x = 0.75, .y = 0.75, .z = 6 }, .direction = .{ .x = 0, .y = 0, .z = -1 } }));
}

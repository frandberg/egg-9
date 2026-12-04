//! A convex shape against a whole collision mesh: the triangles near it found through the tree, each met
//! (`narrow/triangle.zig`), and their points gathered into one manifold per way the mesh pushes — a box
//! on a floor one, a box in a corner two, the floor's and the wall's — each cut to four points.

const std = @import("std");
const math = @import("math");
const utils = @import("utils");
const tree = @import("tree.zig");
const manifold_file = @import("../narrow/manifold.zig");
const triangle_file = @import("../narrow/triangle.zig");
const Placed = @import("../shapes.zig").Placed;

const Manifold = manifold_file.Manifold;
const Vec3f = math.Vec3f;
const Vector = math.Vector;

/// The most ways one shape is pushed by one mesh at once: a corner of a room is three.
pub const max_manifolds = 6;

/// Two triangles' normals within this of each other push one way: about 2.6°.
const same_way_cos = 0.999;

pub const Manifolds = utils.BoundedArray(Manifold, max_manifolds);

/// The points one way gathers before they are cut to four: more than one triangle's worth, so a shape
/// over a seam keeps the corners from both sides.
const Gathering = struct {
    normal: Vec3f,
    points: utils.BoundedArray(Manifold.Point, 16) = .{},

    fn add(self: *Gathering, point: Manifold.Point) void {
        if (self.points.len == @TypeOf(self.points).capacity) {
            const kept = manifold_file.reduce(self.points.constSlice(), self.normal);
            self.points.clear();
            self.points.appendSlice(kept.constSlice()) catch unreachable;
        }
        self.points.append(point) catch unreachable;
    }
};

/// How `shape` — a sphere, a capsule or a box — touches `mesh`: a manifold per way it is pushed, each
/// normal from the shape toward the mesh, none when they are farther apart than `margin`. A point's id
/// is its triangle's, mixed with what touched in it.
pub fn collideMesh(shape: Placed, mesh: Placed.Mesh, margin: f32) Manifolds {
    const reach = shape.bounds().expand(@max(margin, 0));
    var gatherings: [max_manifolds]Gathering = undefined;
    var count: usize = 0;
    var overlaps: tree.Overlaps = .init(mesh.mesh.parts, reach.placed(mesh.inverse));
    while (overlaps.next()) |index| {
        const triangle = placeTriangle(mesh, index);
        var triangle_box: math.AABB3f = .empty;
        for (triangle.corners) |corner| triangle_box = triangle_box.extend(corner);
        if (!triangle_box.overlaps(reach)) continue;
        const met = triangle_file.collideTriangle(shape, triangle, margin) orelse continue;
        const way = findWay(gatherings[0..count], met.normal) orelse blk: {
            if (count == max_manifolds) continue;
            gatherings[count] = .{ .normal = met.normal };
            count += 1;
            break :blk &gatherings[count - 1];
        };
        for (met.points.constSlice()) |point| way.add(.{ .position = point.position, .depth = point.depth, .id = index *% 0x9E3779B1 ^ point.id });
    }
    var manifolds: Manifolds = .{};
    for (gatherings[0..count]) |gathering| {
        manifolds.append(.{ .normal = gathering.normal, .points = manifold_file.reduce(gathering.points.constSlice(), gathering.normal) }) catch unreachable;
    }
    return manifolds;
}

fn findWay(gatherings: []Gathering, normal: Vec3f) ?*Gathering {
    for (gatherings) |*gathering| if (Vector.dot(gathering.normal, normal) > same_way_cos) return gathering;
    return null;
}

/// The mesh's triangle `index` in the world. A mirror turns a triangle inside out, so its corners are
/// put back round the right way, its edges with them.
pub fn placeTriangle(mesh: Placed.Mesh, index: u32) triangle_file.Triangle {
    const parts = mesh.mesh.parts;
    const corners = parts.triangles[index];
    var placed: [3]Vec3f = undefined;
    for (&placed, corners) |*corner, at| corner.* = math.Matrix.mulVecAffine(mesh.placement, tree.corner(parts, at));
    const edges = parts.edges[index];
    if (!mesh.mirrored) return .{ .corners = placed, .edges = edges };
    // Corners 0, 2, 1: the edge from 0 is the old one from 2, from 2 the old from 1, from 1 the old from 0.
    const bit = struct {
        fn of(value: u8, edge: u3) u8 {
            return (value >> edge) & 1;
        }
    }.of;
    return .{ .corners = .{ placed[0], placed[2], placed[1] }, .edges = bit(edges, 2) | bit(edges, 1) << 1 | bit(edges, 0) << 2 };
}

const testing = std.testing;
const fixtures = @import("../fixtures.zig");
const shapes = @import("../shapes.zig");

fn placeShape(collider: shapes.Collider, position: Vec3f, rotation: math.Quat) Placed {
    return Placed.place(collider, position, rotation, null);
}

/// A floor of 4 by 4 meters on y = 0, two triangles, outward up, the diagonal not real; and a wall of
/// two along its x = 2 side, 2 high, outward toward -x, its diagonal not real either.
fn makeRoom(arena: std.mem.Allocator) !Placed.Mesh {
    const positions = [_][3]f32{
        .{ -2, 0, -2 }, .{ 2, 0, 2 }, .{ -2, 0, 2 }, .{ 2, 0, -2 },
        .{ 2, 2, -2 },  .{ 2, 2, 2 },
    };
    // Floor: (0, 1, 2) and (0, 3, 1), up. Wall at x = 2: (3, 4, 5) and (3, 5, 1), toward -x.
    const triangles = [_][3]u32{ .{ 0, 1, 2 }, .{ 0, 3, 1 }, .{ 3, 4, 5 }, .{ 3, 5, 1 } };
    const edges = [_]u8{ 0b110, 0b011, 0b011, 0b110 };
    const parts = try fixtures.buildTree(arena, try arena.dupe([3]f32, &positions), try arena.dupe([3]u32, &triangles), try arena.dupe(u8, &edges));
    const loaded = try fixtures.loaded(arena, parts);
    return Placed.place(.{ .shape = .{ .mesh = .{ .mesh = .fromInt(0x00000000_0000_4000_8000_000000000001) } } }, .{ .x = 0, .y = 0, .z = 0 }, .identity, .{ .mesh = loaded, .scale = .{ .x = 1, .y = 1, .z = 1 } }).mesh;
}

test "the room's floor is outward up and its wall toward the room" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const room = try makeRoom(arena.allocator());
    try testing.expect(placeTriangle(room, 0).normal().y > 0.999);
    try testing.expect(placeTriangle(room, 1).normal().y > 0.999);
    try testing.expect(placeTriangle(room, 2).normal().x < -0.999);
    try testing.expect(placeTriangle(room, 3).normal().x < -0.999);
}

test "a box on the floor over its diagonal is pushed one way, up, at four points" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const room = try makeRoom(arena.allocator());
    const box = placeShape(.{ .shape = .{ .box = .{} } }, .{ .x = -0.2, .y = 0.47, .z = 0.1 }, math.Quat.fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, 0.5));
    const found = collideMesh(box, room, 0);
    try testing.expectEqual(@as(usize, 1), found.len);
    const manifold = found.constSlice()[0];
    try testing.expect(manifold.normal.y < -0.999);
    try testing.expectEqual(@as(usize, 4), manifold.points.len);
    for (manifold.points.constSlice()) |point| try testing.expectApproxEqAbs(@as(f32, 0.03), point.depth, 1e-4);
}

test "a box in the corner of floor and wall is pushed two ways" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const room = try makeRoom(arena.allocator());
    const box = placeShape(.{ .shape = .{ .box = .{} } }, .{ .x = 1.52, .y = 0.48, .z = 0 }, .identity);
    const found = collideMesh(box, room, 0);
    try testing.expectEqual(@as(usize, 2), found.len);
    var down = false;
    var across = false;
    for (found.constSlice()) |manifold| {
        down = down or manifold.normal.y < -0.999;
        across = across or manifold.normal.x > 0.999;
    }
    try testing.expect(down and across);
}

test "a mirrored mesh keeps its triangles outward and its edges where they were" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var room = try makeRoom(arena.allocator());
    const loaded = room.mesh;
    room = Placed.place(.{ .shape = .{ .mesh = .{ .mesh = .fromInt(0x00000000_0000_4000_8000_000000000001) } } }, .{ .x = 0, .y = 0, .z = 0 }, .identity, .{ .mesh = loaded, .scale = .{ .x = -1, .y = 1, .z = 1 } }).mesh;
    // Mirrored in x the wall is at x = -2, still facing into the room — now toward +x.
    try testing.expect(placeTriangle(room, 2).normal().x > 0.999);
    try testing.expect(placeTriangle(room, 0).normal().y > 0.999);
    // The floor's diagonal still not real, its sides still real.
    const floor = placeTriangle(room, 0);
    for (0..3) |edge| {
        const a = floor.corners[edge];
        const b = floor.corners[(edge + 1) % 3];
        const diagonal = @abs(a.x - b.x) > 1 and @abs(a.z - b.z) > 1;
        try testing.expectEqual(!diagonal, floor.edges & (@as(u8, 1) << @intCast(edge)) != 0);
    }
}

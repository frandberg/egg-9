//! A convex shape against one triangle of a mesh, from either side: rounded shapes by their cores'
//! nearest points, a box by the thirteen separating axes a box and a triangle can be told apart along —
//! the triangle's normal, the box's three, and the nine crossings of an edge of each.
//!
//! **An edge that is not real is read as the face** (`asset.CollisionMeshLayout`'s edges): a contact the
//! triangle makes at such an edge, or at a corner between two, takes the triangle's own normal, as
//! though the face went on — which its neighbor does. So a box slid across a floor's diagonal, or a
//! capsule across the seam of two triangles, meets a flat floor all the way, never the lip of a ridge
//! that is not there.

const std = @import("std");
const math = @import("math");
const closest = @import("closest.zig");
const clip = @import("clip.zig");
const manifold_file = @import("manifold.zig");
const Box = @import("../shapes.zig").Placed.Box;
const Placed = @import("../shapes.zig").Placed;

const Manifold = manifold_file.Manifold;
const Vec3f = math.Vec3f;
const Vector = math.Vector;

const add = Vector.add;
const sub = Vector.sub;
const dot = Vector.dot;
const scale = Vector.mulScalar;

/// One triangle of a mesh in the world: outward where its corners go round counterclockwise seen from
/// outside, so `cross(c - a, b - a)` points out, as the format has it.
pub const Triangle = struct {
    corners: [3]Vec3f,
    /// Bit `i` set when the edge from corner `i` to the next is real.
    edges: u8,

    /// Outward, unit length.
    pub fn normal(self: Triangle) Vec3f {
        return Vector.normalize(Vector.cross3(sub(self.corners[2], self.corners[0]), sub(self.corners[1], self.corners[0])));
    }

    fn isEdgeReal(self: Triangle, edge: usize) bool {
        return self.edges & (@as(u8, 1) << @intCast(edge)) != 0;
    }

    /// Whether a contact on `feature` is read as itself, rather than as the face: an edge when it is
    /// real, a corner when either edge meeting there is.
    fn isReal(self: Triangle, feature: closest.Feature) bool {
        return switch (feature) {
            .face => true,
            .edge => |edge| self.isEdgeReal(edge),
            .corner => |corner| self.isEdgeReal(corner) or self.isEdgeReal((@as(usize, corner) + 2) % 3),
        };
    }
};

/// How `shape`, a sphere, a capsule or a box, touches `triangle`, the normal from the shape toward the
/// triangle — or `null` when they are farther apart than `margin`. The triangle has two sides: its
/// normal is turned toward whichever the shape's center is on.
pub fn collideTriangle(shape: Placed, triangle: Triangle, margin: f32) ?Manifold {
    return switch (shape) {
        .sphere => |sphere| collideRounded(&.{sphere.center}, sphere.radius, triangle, margin),
        .capsule => |capsule| collideRounded(&.{ capsule.a, capsule.b }, capsule.radius, triangle, margin),
        .box => |box| collideBox(box, triangle, margin),
        .mesh => unreachable,
    };
}

/// The triangle's normal turned toward `point`'s side, unit length: the way out of the face for what
/// is there.
fn faceToward(triangle: Triangle, point: Vec3f) Vec3f {
    const outward = triangle.normal();
    return if (dot(sub(point, triangle.corners[0]), outward) < 0) scale(outward, -1) else outward;
}

/// A sphere's center or a capsule's segment, grown by `radius`, against the triangle.
fn collideRounded(core: []const Vec3f, radius: f32, triangle: Triangle, margin: f32) ?Manifold {
    const first = core[0];
    const last = core[core.len - 1];
    const center = scale(add(first, last), 0.5);
    const face = faceToward(triangle, center);
    const a, const b, const c = triangle.corners;
    const nearest = closest.closestSegmentTriangle(first, last, a, b, c);
    const between = sub(nearest.on_triangle.point, nearest.on_segment);
    const distance = Vector.length(between);
    // Apart, at a real feature: along the line between the nearest points.
    if (distance > 1e-6 and triangle.isReal(nearest.on_triangle.feature)) {
        const separation = distance - radius;
        if (separation >= margin) return null;
        const normal = scale(between, 1 / distance);
        var manifold: Manifold = .{ .normal = normal };
        if (core.len == 2 and nearest.on_triangle.feature == .face) {
            if (clipToTriangle(first, last, radius, triangle, face, margin)) |lying| return lying;
        }
        manifold.points.append(.{
            .position = scale(add(add(nearest.on_segment, scale(normal, radius)), nearest.on_triangle.point), 0.5),
            .depth = -separation,
            .id = featureId(nearest.on_triangle.feature),
        }) catch unreachable;
        return manifold;
    }
    // Through the face, or at an edge or corner read as the face: along the face's normal.
    if (core.len == 2) if (clipToTriangle(first, last, radius, triangle, face, margin)) |lying| return lying;
    const deepest = if (dot(sub(first, a), face) <= dot(sub(last, a), face)) first else last;
    const separation = dot(sub(deepest, a), face) - radius;
    if (separation >= margin) return null;
    var manifold: Manifold = .{ .normal = scale(face, -1) };
    const surface = sub(deepest, scale(face, radius));
    manifold.points.append(.{ .position = sub(surface, scale(face, separation / 2)), .depth = -separation, .id = 0x7 }) catch unreachable;
    return manifold;
}

fn featureId(feature: closest.Feature) u32 {
    return switch (feature) {
        .corner => |corner| corner,
        .edge => |edge| 0x3 + @as(u32, edge),
        .face => 0x7,
    };
}

/// A capsule's segment lying along the face — square to its normal within about 3° — at the two ends of
/// what of it is over the triangle, each as deep as it is; `null` for anything else.
fn clipToTriangle(first: Vec3f, last: Vec3f, radius: f32, triangle: Triangle, face: Vec3f, margin: f32) ?Manifold {
    const along = sub(last, first);
    const length = Vector.length(along);
    if (length < 1e-6 or @abs(dot(along, face)) > 0.05 * length) return null;
    var low: f32 = 0;
    var high: f32 = 1;
    // Inside each edge's side: the plane through the edge, square to the face.
    for (0..3) |edge| {
        const from = triangle.corners[edge];
        const to = triangle.corners[(edge + 1) % 3];
        var inward = Vector.cross3(face, sub(to, from));
        if (dot(inward, sub(triangle.corners[(edge + 2) % 3], from)) < 0) inward = scale(inward, -1);
        const start = dot(sub(first, from), inward);
        const step = dot(along, inward);
        if (@abs(step) < 1e-12) {
            if (start < 0) return null;
            continue;
        }
        const crossing = -start / step;
        if (step > 0) low = @max(low, crossing) else high = @min(high, crossing);
    }
    if (low > high) return null;
    var manifold: Manifold = .{ .normal = scale(face, -1) };
    for ([2]f32{ low, high }, 0..) |at, id| {
        if (id == 1 and high - low < 1e-6) break;
        const point = add(first, scale(along, at));
        const separation = dot(sub(point, triangle.corners[0]), face) - radius;
        if (separation >= margin) continue;
        const surface = sub(point, scale(face, radius));
        manifold.points.append(.{ .position = sub(surface, scale(face, separation / 2)), .depth = -separation, .id = 0x8 + @as(u32, @intCast(id)) }) catch unreachable;
    }
    return if (manifold.points.len > 0) manifold else null;
}

/// How much shallower an axis other than the face's must be before it is taken, as for two boxes.
const face_preference = 5e-3;
const face_preference_share = 0.05;

const Axis = union(enum) {
    /// The triangle's normal.
    face,
    /// The box's own axis.
    box: usize,
    /// The crossing of the box's axis and the triangle's edge.
    crossing: struct { box_axis: usize, edge: usize },
};

fn collideBox(box: Box, triangle: Triangle, margin: f32) ?Manifold {
    const face = faceToward(triangle, box.center);
    var best: struct { separation: f32, normal: Vec3f, axis: Axis } = .{ .separation = -std.math.inf(f32), .normal = scale(face, -1), .axis = .face };
    // The face's: how far the box's lowest point toward it is above it.
    const face_separation = dot(sub(box.center, triangle.corners[0]), face) - box.reachAlong(face);
    if (face_separation >= margin) return null;
    best.separation = face_separation;
    var preferred = face_separation;
    for (0..3) |axis| {
        const separation, const normal = separateAlong(box, triangle, box.axes[axis]) orelse continue;
        if (separation >= margin) return null;
        if (separation > best.separation + @max(face_preference, face_preference_share * @abs(preferred))) {
            best = .{ .separation = separation, .normal = normal, .axis = .{ .box = axis } };
        }
    }
    preferred = best.separation;
    for (0..3) |box_axis| for (0..3) |edge| {
        // Crossing an edge that is not real says nothing: the face goes on there.
        if (!triangle.isEdgeReal(edge)) continue;
        const along = sub(triangle.corners[(edge + 1) % 3], triangle.corners[edge]);
        const crossed = Vector.cross3(box.axes[box_axis], along);
        const length = Vector.length(crossed);
        if (length < 1e-4 * Vector.length(along)) continue;
        const separation, const normal = separateAlong(box, triangle, scale(crossed, 1 / length)) orelse continue;
        if (separation >= margin) return null;
        if (separation > best.separation + @max(face_preference, face_preference_share * @abs(preferred))) {
            best = .{ .separation = separation, .normal = normal, .axis = .{ .crossing = .{ .box_axis = box_axis, .edge = edge } } };
        }
    };
    switch (best.axis) {
        .face => return clipBoxToTriangle(box, triangle, face, margin),
        .box => |axis| {
            // Against a box face, the triangle reaches it with a corner, an edge or all of it: a
            // feature that is not real is the face instead.
            const reached = reachingFeature(triangle, best.normal);
            if (!triangle.isReal(reached)) return clipBoxToTriangle(box, triangle, face, margin);
            return clipTriangleToBox(box, triangle, axis, best.normal, margin);
        },
        .crossing => |crossing| {
            const edge_of_box = box.supportEdge(crossing.box_axis, best.normal);
            const pair = closest.closestBetweenSegments(edge_of_box[0], edge_of_box[1], triangle.corners[crossing.edge], triangle.corners[(crossing.edge + 1) % 3]);
            var manifold: Manifold = .{ .normal = best.normal };
            manifold.points.append(.{
                .position = scale(add(pair.on_first, pair.on_second), 0.5),
                .depth = -best.separation,
                .id = 0x40 | @as(u32, @intCast(crossing.box_axis * 3 + crossing.edge)),
            }) catch unreachable;
            return manifold;
        },
    }
}

/// How far apart the box and the triangle are along `unit`, and the way from the box toward the
/// triangle along it; `null` for a direction of no length.
fn separateAlong(box: Box, triangle: Triangle, unit: Vec3f) ?struct { f32, Vec3f } {
    if (Vector.length(unit) < 0.5) return null;
    var low = std.math.inf(f32);
    var high = -std.math.inf(f32);
    for (triangle.corners) |corner| {
        low = @min(low, dot(corner, unit));
        high = @max(high, dot(corner, unit));
    }
    const center = dot(box.center, unit);
    const reach = box.reachAlong(unit);
    const above = low - (center + reach);
    const below = (center - reach) - high;
    return if (above > below) .{ above, unit } else .{ below, scale(unit, -1) };
}

/// The triangle's feature nearest the box along `normal`, the way from the box toward it: the corners
/// that reach least far along it, within a hair.
fn reachingFeature(triangle: Triangle, normal: Vec3f) closest.Feature {
    var least = std.math.inf(f32);
    for (triangle.corners) |corner| least = @min(least, dot(corner, normal));
    var reaching: [3]bool = undefined;
    var count: usize = 0;
    for (triangle.corners, 0..) |corner, at| {
        reaching[at] = dot(corner, normal) - least < 1e-4;
        count += @intFromBool(reaching[at]);
    }
    return switch (count) {
        1 => .{ .corner = @intCast(std.mem.indexOfScalar(bool, &reaching, true).?) },
        2 => .{ .edge = if (!reaching[2]) 0 else if (!reaching[0]) 1 else 2 },
        else => .face,
    };
}

/// The box's face most turned against the triangle's, clipped to the triangle's three sides: the face's
/// contact, the normal the triangle's.
fn clipBoxToTriangle(box: Box, triangle: Triangle, face: Vec3f, margin: f32) ?Manifold {
    var incident_axis: usize = 0;
    for (1..3) |candidate| if (@abs(dot(box.axes[candidate], face)) > @abs(dot(box.axes[incident_axis], face))) {
        incident_axis = candidate;
    };
    const halves = [3]f32{ box.half_extents.x, box.half_extents.y, box.half_extents.z };
    const sign: f32 = if (dot(box.axes[incident_axis], face) > 0) -1 else 1;
    const center = add(box.center, scale(box.axes[incident_axis], sign * halves[incident_axis]));
    const u_axis = (incident_axis + 1) % 3;
    const v_axis = (incident_axis + 2) % 3;
    const u = scale(box.axes[u_axis], halves[u_axis]);
    const v = scale(box.axes[v_axis], halves[v_axis]);
    var polygon = clip.fromCorners(&.{ sub(sub(center, u), v), sub(add(center, u), v), add(add(center, u), v), add(sub(center, u), v) });
    for (0..3) |edge| {
        const from = triangle.corners[edge];
        const to = triangle.corners[(edge + 1) % 3];
        var outward = Vector.normalize(Vector.cross3(sub(to, from), face));
        if (dot(outward, sub(triangle.corners[(edge + 2) % 3], from)) > 0) outward = scale(outward, -1);
        polygon = clip.clip(polygon, outward, dot(outward, from), @intCast(edge));
    }
    var points: [8]Manifold.Point = undefined;
    var count: usize = 0;
    const incident_face: u32 = @intCast(incident_axis * 2 + @intFromBool(sign < 0));
    for (polygon.constSlice()) |vertex| {
        const separation = dot(sub(vertex.point, triangle.corners[0]), face);
        if (separation >= margin) continue;
        points[count] = .{ .position = sub(vertex.point, scale(face, separation / 2)), .depth = -separation, .id = incident_face << 12 | vertex.id };
        count += 1;
    }
    if (count == 0) return null;
    return .{ .normal = scale(face, -1), .points = manifold_file.reduce(points[0..count], face) };
}

/// The triangle clipped to the box's face along `axis` that looks toward it: the box face's contact,
/// `normal` the way from the box toward the triangle.
fn clipTriangleToBox(box: Box, triangle: Triangle, axis: usize, normal: Vec3f, margin: f32) ?Manifold {
    const halves = [3]f32{ box.half_extents.x, box.half_extents.y, box.half_extents.z };
    const face_center = add(box.center, scale(normal, halves[axis]));
    var polygon = clip.fromCorners(&triangle.corners);
    var side: u32 = 0;
    for (0..3) |other| {
        if (other == axis) continue;
        for ([2]f32{ 1, -1 }) |sign| {
            const outward = scale(box.axes[other], sign);
            polygon = clip.clip(polygon, outward, dot(outward, box.center) + halves[other], side);
            side += 1;
        }
    }
    var points: [8]Manifold.Point = undefined;
    var count: usize = 0;
    const box_face: u32 = @intCast(axis * 2 + @intFromBool(dot(normal, box.axes[axis]) < 0));
    for (polygon.constSlice()) |vertex| {
        const separation = dot(sub(vertex.point, face_center), normal);
        if (separation >= margin) continue;
        points[count] = .{ .position = sub(vertex.point, scale(normal, separation / 2)), .depth = -separation, .id = 0x80 << 12 | box_face << 12 | vertex.id };
        count += 1;
    }
    if (count == 0) return null;
    return .{ .normal = normal, .points = manifold_file.reduce(points[0..count], normal) };
}

const testing = std.testing;
const shapes = @import("../shapes.zig");

fn place(collider: shapes.Collider, position: Vec3f, rotation: math.Quat) Placed {
    return Placed.place(collider, position, rotation, null);
}

/// A floor of two triangles on y = 0 from -2 to 2, outward up, its diagonal from (-2, 0, -2) to
/// (2, 0, 2) not a real edge.
const floor = [2]Triangle{
    .{ .corners = .{ .{ .x = -2, .y = 0, .z = -2 }, .{ .x = 2, .y = 0, .z = 2 }, .{ .x = -2, .y = 0, .z = 2 } }, .edges = 0b110 },
    .{ .corners = .{ .{ .x = -2, .y = 0, .z = -2 }, .{ .x = 2, .y = 0, .z = -2 }, .{ .x = 2, .y = 0, .z = 2 } }, .edges = 0b011 },
};

test "a floor's triangles are outward up" {
    for (floor) |triangle| try testing.expect(triangle.normal().y > 0.999);
}

test "a box slid across a floor's diagonal meets the floor face on, from either triangle" {
    // Turned a little about y, sunk 0.05, centered on the diagonal: each triangle holds part of it.
    for (0..20) |step| {
        const along = -1.5 + @as(f32, @floatFromInt(step)) * 0.15;
        const box = place(.{ .shape = .{ .box = .{} } }, .{ .x = along, .y = 0.45, .z = along }, math.Quat.fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, 0.3)).box;
        for (floor) |triangle| {
            const manifold = collideTriangle(.{ .box = box }, triangle, 0) orelse continue;
            try testing.expect(manifold.normal.y < -0.999);
            for (manifold.points.constSlice()) |point| try testing.expectApproxEqAbs(@as(f32, 0.05), point.depth, 1e-4);
        }
    }
}

test "a box stood on its corner just past the floor's diagonal is not pushed sideways by the triangle beside it" {
    // Its long diagonal upright: turned an eighth about x, then 35.26° about z. Its lowest corner is
    // √¾ below its center, put 0.03 into the floor a hair to the other side of the diagonal.
    const upright = math.Quat.fromAxisAngle(.{ .x = 0, .y = 0, .z = 1 }, std.math.atan(1 / @sqrt(@as(f32, 2)))).mul(math.Quat.fromAxisAngle(.{ .x = 1, .y = 0, .z = 0 }, std.math.pi / 4.0));
    const reach = @sqrt(@as(f32, 0.75));
    for ([_]f32{ 0.01, 0.02, 0.04 }) |past| {
        const box = place(.{ .shape = .{ .box = .{} } }, .{ .x = 0.3 + past, .y = reach - 0.03, .z = 0.3 - past }, upright).box;
        const manifold = collideTriangle(.{ .box = box }, floor[0], 0) orelse continue;
        try testing.expect(manifold.normal.y < -0.999);
    }
}

test "the same box over a real edge — the floor's outer one — is met by the edge" {
    // Half over the floor's edge at x = 2, sunk 0.05 and tipped so its corner leads.
    const box = place(.{ .shape = .{ .box = .{} } }, .{ .x = 2.45, .y = 0.2, .z = 0 }, math.Quat.fromAxisAngle(.{ .x = 0, .y = 0, .z = 1 }, 0.7)).box;
    const manifold = collideTriangle(.{ .box = box }, floor[1], 0).?;
    // Not straight down: the edge pushes it outward too.
    try testing.expect(manifold.normal.y > -0.999);
}

test "a capsule lying across the floor's seam stays on the face, at the ends of what is over each triangle" {
    for (0..21) |step| {
        const shift = -1 + @as(f32, @floatFromInt(step)) * 0.1;
        const capsule = place(.{ .shape = .{ .capsule = .{ .radius = 0.3, .half_height = 0.8 } }, .rotation = math.Quat.fromAxisAngle(.{ .x = 0, .y = 0, .z = 1 }, std.math.pi / 2.0) }, .{ .x = shift, .y = 0.28, .z = 0 }, .identity);
        for (floor) |triangle| {
            const manifold = collideTriangle(capsule, triangle, 0) orelse continue;
            try testing.expect(manifold.normal.y < -0.999);
            for (manifold.points.constSlice()) |point| try testing.expectApproxEqAbs(@as(f32, 0.02), point.depth, 1e-4);
        }
    }
}

test "a sphere over a cube's real edge is pushed off it along the line to its center" {
    // The top face's triangle of a unit cube that holds its edge along z at x = 1, every edge real.
    const top: Triangle = .{ .corners = .{ .{ .x = 0, .y = 1, .z = 0 }, .{ .x = 1, .y = 1, .z = 0 }, .{ .x = 1, .y = 1, .z = 1 } }, .edges = 0b111 };
    // Out past the edge at x = 1 and up, 0.4 from the edge's point (1, 1, 0.5).
    const sphere = place(.{ .shape = .{ .sphere = .{ .radius = 0.5 } } }, .{ .x = 1 + 0.4 * 0.6, .y = 1 + 0.4 * 0.8, .z = 0.5 }, .identity);
    const manifold = collideTriangle(sphere, top, 0).?;
    try testing.expectApproxEqAbs(@as(f32, -0.6), manifold.normal.x, 1e-4);
    try testing.expectApproxEqAbs(@as(f32, -0.8), manifold.normal.y, 1e-4);
    try testing.expectApproxEqAbs(@as(f32, 0.1), manifold.points.constSlice()[0].depth, 1e-4);
    // The same edge not real, the face's normal instead.
    var flat = top;
    flat.edges = 0;
    try testing.expect(collideTriangle(sphere, flat, 0).?.normal.y < -0.999);
}

test "a triangle is met from either side" {
    const below = place(.{ .shape = .{ .sphere = .{ .radius = 0.5 } } }, .{ .x = 0.5, .y = -0.4, .z = 0.5 }, .identity);
    try testing.expect(collideTriangle(below, floor[0], 0).?.normal.y > 0.999);
}

//! Two boxes, by separating axes: the fifteen along which two boxes can be told apart — each's three face
//! normals and the nine crossings of an edge of each — the one they overlap least along is the contact's
//! normal. Along a face's, the other box's face most turned against it is clipped to the first's sides
//! (`clip.zig`): up to four points, a box resting flat on another at its corners. Along a crossing, the
//! two edges' nearest points: one.

const std = @import("std");
const math = @import("math");
const manifold_file = @import("manifold.zig");
const closest = @import("closest.zig");
const clip = @import("clip.zig");
const Box = @import("../shapes.zig").Placed.Box;

const Manifold = manifold_file.Manifold;
const Vec3f = math.Vec3f;
const Vector = math.Vector;

const add = Vector.add;
const sub = Vector.sub;
const dot = Vector.dot;
const scale = Vector.mulScalar;

/// How much shallower a crossing must be than the best face before it is taken — 5 mm, or a twentieth of
/// the face's depth if more: a face's points hold a box still where an edge's one would let it rock, and
/// two faces nearly flat on each other have crossings nearly along their normals, so a near tie goes to
/// the face.
const edge_preference = 5e-3;
const edge_preference_share = 0.05;

/// How two boxes touch, the normal from `first` toward `second`, or `null` when they are farther apart
/// than `margin` along some axis.
pub fn collideBoxes(first: Box, second: Box, margin: f32) ?Manifold {
    const between = sub(second.center, first.center);
    var face: struct { separation: f32, owner: u1, axis: usize } = .{ .separation = -std.math.inf(f32), .owner = 0, .axis = 0 };
    for ([2]Box{ first, second }, 0..) |box, owner| for (0..3) |axis| {
        const unit = box.axes[axis];
        const separation = @abs(dot(between, unit)) - first.reachAlong(unit) - second.reachAlong(unit);
        if (separation >= margin) return null;
        if (separation > face.separation) face = .{ .separation = separation, .owner = @intCast(owner), .axis = axis };
    };
    var edge: ?struct { separation: f32, normal: Vec3f, first_axis: usize, second_axis: usize } = null;
    for (0..3) |i| for (0..3) |j| {
        const crossed = Vector.cross3(first.axes[i], second.axes[j]);
        const length = Vector.length(crossed);
        // Edges nearly parallel say nothing a face's axis does not.
        if (length < 1e-4) continue;
        const unit = scale(crossed, 1 / length);
        const separation = @abs(dot(between, unit)) - first.reachAlong(unit) - second.reachAlong(unit);
        if (separation >= margin) return null;
        if (edge == null or separation > edge.?.separation) edge = .{ .separation = separation, .normal = unit, .first_axis = i, .second_axis = j };
    };
    if (edge) |crossing| if (crossing.separation > face.separation + @max(edge_preference, edge_preference_share * @abs(face.separation))) {
        const normal = if (dot(between, crossing.normal) < 0) scale(crossing.normal, -1) else crossing.normal;
        return collideEdges(first, second, normal, crossing.first_axis, crossing.second_axis, crossing.separation);
    };
    const reference = if (face.owner == 0) first else second;
    const incident = if (face.owner == 0) second else first;
    // The reference face looks toward the incident box.
    const toward = if (face.owner == 0) between else scale(between, -1);
    const outward = if (dot(toward, reference.axes[face.axis]) < 0) scale(reference.axes[face.axis], -1) else reference.axes[face.axis];
    var manifold = collideFaces(reference, incident, face.axis, outward, margin) orelse return null;
    // The normal runs from the first box to the second: the reference face's when it is the first's.
    manifold.normal = if (face.owner == 0) outward else scale(outward, -1);
    for (manifold.points.slice()) |*point| point.id |= @as(u32, face.owner) << 20;
    return manifold;
}

/// The incident box's face most turned against the reference face — the one whose outward normal is
/// along `outward` — clipped to the reference face's sides, the points not past the reference face by
/// `margin` or more.
fn collideFaces(reference: Box, incident: Box, axis: usize, outward: Vec3f, margin: f32) ?Manifold {
    const halves = halvesOf(reference);
    const face_center = add(reference.center, scale(outward, halves[axis]));
    // The incident face: its axis most along the normal, on the side facing back at the reference.
    var incident_axis: usize = 0;
    for (1..3) |candidate| if (@abs(dot(incident.axes[candidate], outward)) > @abs(dot(incident.axes[incident_axis], outward))) {
        incident_axis = candidate;
    };
    const incident_halves = halvesOf(incident);
    const incident_sign: f32 = if (dot(incident.axes[incident_axis], outward) > 0) -1 else 1;
    const incident_center = add(incident.center, scale(incident.axes[incident_axis], incident_sign * incident_halves[incident_axis]));
    const u_axis = (incident_axis + 1) % 3;
    const v_axis = (incident_axis + 2) % 3;
    const u = scale(incident.axes[u_axis], incident_halves[u_axis]);
    const v = scale(incident.axes[v_axis], incident_halves[v_axis]);
    var polygon = clip.fromCorners(&.{
        sub(sub(incident_center, u), v),
        sub(add(incident_center, u), v),
        add(add(incident_center, u), v),
        add(sub(incident_center, u), v),
    });
    // Clipped to the reference face's four sides.
    var side: u32 = 0;
    for (0..3) |other| {
        if (other == axis) continue;
        for ([2]f32{ 1, -1 }) |sign| {
            const normal = scale(reference.axes[other], sign);
            polygon = clip.clip(polygon, normal, dot(normal, reference.center) + halves[other], side);
            side += 1;
        }
    }
    var points: [8]Manifold.Point = undefined;
    var count: usize = 0;
    const faces: u32 = @intCast(axis * 2 + @intFromBool(dot(outward, reference.axes[axis]) < 0));
    const incident_face: u32 = @intCast(incident_axis * 2 + @intFromBool(incident_sign < 0));
    for (polygon.constSlice()) |vertex| {
        const separation = dot(sub(vertex.point, face_center), outward);
        if (separation >= margin) continue;
        points[count] = .{
            // Midway between the incident point and its shadow on the reference face.
            .position = sub(vertex.point, scale(outward, separation / 2)),
            .depth = -separation,
            .id = faces << 16 | incident_face << 12 | vertex.id,
        };
        count += 1;
    }
    if (count == 0) return null;
    return .{ .normal = outward, .points = manifold_file.reduce(points[0..count], outward) };
}

/// Two boxes touching edge to edge: the edge of the first along its axis `first_axis` farthest along
/// `normal`, and the second's along `second_axis` farthest against it, at their nearest points.
fn collideEdges(first: Box, second: Box, normal: Vec3f, first_axis: usize, second_axis: usize, separation: f32) Manifold {
    const a = first.supportEdge(first_axis, normal);
    const b = second.supportEdge(second_axis, scale(normal, -1));
    const pair = closest.closestBetweenSegments(a[0], a[1], b[0], b[1]);
    var manifold: Manifold = .{ .normal = normal };
    manifold.points.append(.{
        .position = scale(add(pair.on_first, pair.on_second), 0.5),
        .depth = -separation,
        .id = 1 << 21 | @as(u32, @intCast(first_axis * 3 + second_axis)),
    }) catch unreachable;
    return manifold;
}

fn halvesOf(box: Box) [3]f32 {
    return .{ box.half_extents.x, box.half_extents.y, box.half_extents.z };
}

const testing = std.testing;
const shapes = @import("../shapes.zig");

fn placeBox(size: Vec3f, position: Vec3f, rotation: math.Quat) Box {
    return shapes.Placed.place(.{ .shape = .{ .box = .{ .size = size } } }, position, rotation, null).box;
}

test "a box resting flat on a wider one touches at its four bottom corners, as deep as it sinks" {
    const floor = placeBox(.{ .x = 10, .y = 1, .z = 10 }, .{ .x = 0, .y = -0.5, .z = 0 }, .identity);
    const crate = placeBox(.{ .x = 1, .y = 1, .z = 1 }, .{ .x = 0.3, .y = 0.45, .z = -0.2 }, math.Quat.fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, 0.4));
    const manifold = collideBoxes(floor, crate, 0).?;
    try testing.expectApproxEqAbs(@as(f32, 1), manifold.normal.y, 1e-6);
    try testing.expectEqual(@as(usize, 4), manifold.points.len);
    for (manifold.points.constSlice()) |point| {
        try testing.expectApproxEqAbs(@as(f32, 0.05), point.depth, 1e-5);
        // Midway between the crate's bottom at -0.05 and the floor's top at 0.
        try testing.expectApproxEqAbs(@as(f32, -0.025), point.position.y, 1e-5);
    }
    // The four corners of the crate's bottom, each once.
    for (crate.corners()) |corner| {
        if (corner.y > 0) continue;
        var found: usize = 0;
        for (manifold.points.constSlice()) |point| {
            if (@abs(point.position.x - corner.x) < 1e-4 and @abs(point.position.z - corner.z) < 1e-4) found += 1;
        }
        try testing.expectEqual(@as(usize, 1), found);
    }
}

test "a box tipped onto its edge touches along the edge, at its two ends" {
    const floor = placeBox(.{ .x = 10, .y = 1, .z = 10 }, .{ .x = 0, .y = -0.5, .z = 0 }, .identity);
    // Turned an eighth about z: its lowest edge, along z, at √½ below its center.
    const crate = placeBox(.{ .x = 1, .y = 1, .z = 1 }, .{ .x = 0, .y = @sqrt(@as(f32, 0.5)) - 0.02, .z = 0 }, math.Quat.fromAxisAngle(.{ .x = 0, .y = 0, .z = 1 }, std.math.pi / 4.0));
    const manifold = collideBoxes(floor, crate, 0).?;
    try testing.expectEqual(@as(usize, 2), manifold.points.len);
    for (manifold.points.constSlice()) |point| {
        try testing.expectApproxEqAbs(@as(f32, 0.02), point.depth, 1e-4);
        try testing.expectApproxEqAbs(@as(f32, 0.5), @abs(point.position.z), 1e-4);
    }
}

test "two boxes edge across edge touch at one point between the edges" {
    // Each turned an eighth, one about x and one about z: their edges cross at right angles.
    const lower = placeBox(.{ .x = 1, .y = 1, .z = 1 }, .{ .x = 0, .y = 0, .z = 0 }, math.Quat.fromAxisAngle(.{ .x = 1, .y = 0, .z = 0 }, std.math.pi / 4.0));
    const reach = @sqrt(@as(f32, 0.5));
    const upper = placeBox(.{ .x = 1, .y = 1, .z = 1 }, .{ .x = 0, .y = 2 * reach - 0.01, .z = 0 }, math.Quat.fromAxisAngle(.{ .x = 0, .y = 0, .z = 1 }, std.math.pi / 4.0));
    const manifold = collideBoxes(lower, upper, 0).?;
    try testing.expectEqual(@as(usize, 1), manifold.points.len);
    try testing.expectApproxEqAbs(@as(f32, 1), manifold.normal.y, 1e-4);
    try testing.expectApproxEqAbs(@as(f32, 0.01), manifold.points.constSlice()[0].depth, 1e-4);
    try testing.expectApproxEqAbs(reach - 0.005, manifold.points.constSlice()[0].position.y, 1e-4);
}

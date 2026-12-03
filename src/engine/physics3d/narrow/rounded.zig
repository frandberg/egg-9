//! Contacts of rounded shapes — a sphere is a point grown by its radius, a capsule a segment — against
//! each other and against a box: the cores' nearest points, grown by the radii. Two parallel capsules, or
//! a capsule lying on a box's face, touch along a line, and get a point at each end of it.

const std = @import("std");
const math = @import("math");
const closest = @import("closest.zig");
const gjk = @import("gjk.zig");
const Manifold = @import("manifold.zig").Manifold;
const Box = @import("../shapes.zig").Placed.Box;

const Vec3f = math.Vec3f;
const Vector = math.Vector;

const add = Vector.add;
const sub = Vector.sub;
const dot = Vector.dot;
const scale = Vector.mulScalar;

/// A rounded shape's core: a sphere's centre or a capsule's segment.
pub const Core = union(enum) {
    point: Vec3f,
    segment: [2]Vec3f,

    fn center(self: Core) Vec3f {
        return switch (self) {
            .point => |point| point,
            .segment => |ends| scale(add(ends[0], ends[1]), 0.5),
        };
    }
};

/// Below this, two directions are parallel: about 3°.
const parallel_sine = 0.05;

/// Two rounded shapes: their cores' nearest points, grown by the radii; two capsules lying along each
/// other touch at both ends of where they overlap.
pub fn collideRounded(first: Core, first_radius: f32, second: Core, second_radius: f32, margin: f32) ?Manifold {
    const a0, const a1 = coreEnds(first);
    const b0, const b1 = coreEnds(second);
    const pair = closest.closestBetweenSegments(a0, a1, b0, b1);
    const between = sub(pair.on_second, pair.on_first);
    const distance = Vector.length(between);
    const reach = first_radius + second_radius;
    if (distance - reach >= margin) return null;
    const normal = if (distance > 1e-6) scale(between, 1 / distance) else across(first, second);
    var manifold: Manifold = .{ .normal = normal };

    const da = sub(a1, a0);
    const db = sub(b1, b0);
    const length_a = Vector.length(da);
    const length_b = Vector.length(db);
    if (length_a > 1e-6 and length_b > 1e-6 and Vector.length(Vector.cross3(da, db)) < parallel_sine * length_a * length_b) {
        // Along each other: the run of the first that the second covers, each end against the second.
        const from = std.math.clamp(dot(sub(b0, a0), da) / (length_a * length_a), 0, 1);
        const to = std.math.clamp(dot(sub(b1, a0), da) / (length_a * length_a), 0, 1);
        if (@abs(to - from) * length_a > 1e-4) {
            for ([2]f32{ @min(from, to), @max(from, to) }, 0..) |at, id| {
                const on_first = add(a0, scale(da, at));
                const on_second = closest.closestOnSegment(on_first, b0, b1).point;
                const separation = dot(sub(on_second, on_first), normal) - reach;
                if (separation >= margin) continue;
                manifold.points.append(midway(on_first, first_radius, on_second, second_radius, normal, separation, @intCast(id))) catch unreachable;
            }
            if (manifold.points.len > 0) return manifold;
        }
    }
    manifold.points.append(midway(pair.on_first, first_radius, pair.on_second, second_radius, normal, distance - reach, 0)) catch unreachable;
    return manifold;
}

fn coreEnds(core: Core) struct { Vec3f, Vec3f } {
    return switch (core) {
        .point => |point| .{ point, point },
        .segment => |segment| .{ segment[0], segment[1] },
    };
}

/// A way out for cores that cross: square to both segments, else to the one, else +y — turned from the
/// first's centre toward the second's.
fn across(first: Core, second: Core) Vec3f {
    const a0, const a1 = coreEnds(first);
    const b0, const b1 = coreEnds(second);
    var normal = Vector.cross3(sub(a1, a0), sub(b1, b0));
    if (Vector.length(normal) < 1e-6) {
        const along = if (Vector.length(sub(a1, a0)) > 1e-6) sub(a1, a0) else sub(b1, b0);
        normal = Vector.cross3(along, .{ .x = 0, .y = 1, .z = 0 });
        if (Vector.length(normal) < 1e-6) normal = Vector.cross3(along, .{ .x = 1, .y = 0, .z = 0 });
    }
    if (Vector.length(normal) < 1e-6) return .{ .x = 0, .y = 1, .z = 0 };
    normal = Vector.normalize(normal);
    return if (dot(normal, sub(second.center(), first.center())) < 0) scale(normal, -1) else normal;
}

/// The point midway between the first core's point grown by its radius along `normal` and the second's
/// grown back.
fn midway(on_first: Vec3f, first_radius: f32, on_second: Vec3f, second_radius: f32, normal: Vec3f, separation: f32, id: u32) Manifold.Point {
    const surface_first = add(on_first, scale(normal, first_radius));
    const surface_second = sub(on_second, scale(normal, second_radius));
    return .{ .position = scale(add(surface_first, surface_second), 0.5), .depth = -separation, .id = id };
}

/// A rounded shape against a box, the normal from the rounded shape toward the box. Apart, by their
/// cores' nearest points; a capsule lying along a face touches at the two ends of what of it is over
/// the face. With its core inside the box, by the axis it is least deep along.
pub fn collideRoundedBox(core: Core, radius: f32, box: Box, margin: f32) ?Manifold {
    const measured = gjk.measureDistance(switch (core) {
        .point => |point| .{ .point = point },
        .segment => |segment| .{ .segment = segment },
    }, .{ .box = box });
    if (!measured.overlap and measured.distance > 1e-5) {
        const separation = measured.distance - radius;
        if (separation >= margin) return null;
        const normal = scale(sub(measured.on_second, measured.on_first), 1 / measured.distance);
        if (onFace(core, radius, box, normal, margin)) |manifold| return manifold;
        var manifold: Manifold = .{ .normal = normal };
        manifold.points.append(midway(measured.on_first, radius, measured.on_second, 0, normal, separation, 0)) catch unreachable;
        return manifold;
    }
    return collideDeep(core, radius, box, margin);
}

/// The box's face `normal` points into, as the face's index: its axis times two, plus one when the face
/// looks along the axis's negative — or `null` when `normal` leans off every face's.
fn findFace(box: Box, normal: Vec3f) ?usize {
    for (0..3) |axis| {
        const along = dot(box.axes[axis], normal);
        // The face looks back along the normal, at the rounded shape.
        if (along < -0.999) return axis * 2;
        if (along > 0.999) return axis * 2 + 1;
    }
    return null;
}

/// A capsule square to `normal` over a face of the box: the two ends of what of it is over the face,
/// each as deep as it is — or `null` for anything else.
fn onFace(core: Core, radius: f32, box: Box, normal: Vec3f, margin: f32) ?Manifold {
    const segment = switch (core) {
        .point => return null,
        .segment => |segment| segment,
    };
    const along = sub(segment[1], segment[0]);
    const length = Vector.length(along);
    if (length < 1e-6 or @abs(dot(along, normal)) > parallel_sine * length) return null;
    const face = findFace(box, normal) orelse return null;
    // The face's own normal, not the nearest points' — exact, so a capsule lying still stays still.
    const axis = box.axes[face / 2];
    return clipToFace(segment, radius, box, face, if (face % 2 == 0) Vector.mulScalar(axis, -1) else axis, margin);
}

/// The part of `segment` over face `face` of the box, its two ends as points of a manifold whose normal
/// is `normal`, the face's inward one: each as deep as its end is past the face, grown by `radius`.
fn clipToFace(segment: [2]Vec3f, radius: f32, box: Box, face: usize, normal: Vec3f, margin: f32) ?Manifold {
    const axis = face / 2;
    const halves = [3]f32{ box.half_extents.x, box.half_extents.y, box.half_extents.z };
    const face_center = sub(box.center, scale(normal, halves[axis]));
    // The segment's run across the face: kept within the face's half extents along its two other axes.
    var low: f32 = 0;
    var high: f32 = 1;
    const along = sub(segment[1], segment[0]);
    for (0..3) |other| {
        if (other == axis) continue;
        const start = dot(sub(segment[0], box.center), box.axes[other]);
        const step = dot(along, box.axes[other]);
        if (@abs(step) < 1e-9) {
            if (@abs(start) > halves[other]) return null;
            continue;
        }
        const t0 = (-halves[other] - start) / step;
        const t1 = (halves[other] - start) / step;
        low = @max(low, @min(t0, t1));
        high = @min(high, @max(t0, t1));
    }
    if (low > high) return null;
    var manifold: Manifold = .{ .normal = normal };
    for ([2]f32{ low, high }, 0..) |at, id| {
        if (id == 1 and high - low < 1e-6) break;
        const point = add(segment[0], scale(along, at));
        // Its distance out of the face, along the face's outward normal, less the radius.
        const separation = dot(sub(point, face_center), scale(normal, -1)) - radius;
        if (separation >= margin) continue;
        const on_face = add(point, scale(normal, separation + radius));
        manifold.points.append(midway(point, radius, on_face, 0, normal, separation, @intCast(face * 2 + id))) catch unreachable;
    }
    return if (manifold.points.len > 0) manifold else null;
}

/// A rounded shape whose core is inside the box, or touches it: by separating axes — the box's three
/// face normals, and for a segment its crossings with them — the one it is least deep along.
fn collideDeep(core: Core, radius: f32, box: Box, margin: f32) ?Manifold {
    const center = core.center();
    const half: Vec3f = switch (core) {
        .point => .{ .x = 0, .y = 0, .z = 0 },
        .segment => |segment| scale(sub(segment[1], segment[0]), 0.5),
    };
    var best: struct { separation: f32, normal: Vec3f, face: ?usize, crossing: ?usize = null } = .{ .separation = -std.math.inf(f32), .normal = .{ .x = 0, .y = 1, .z = 0 }, .face = null };
    const between = sub(box.center, center);
    for (0..3) |axis| {
        const unit = box.axes[axis];
        const distance = dot(between, unit);
        const separation = @abs(distance) - @abs(dot(half, unit)) - box.reachAlong(unit) - radius;
        if (separation > best.separation) {
            const normal = if (distance < 0) scale(unit, -1) else unit;
            best = .{ .separation = separation, .normal = normal, .face = findFace(box, normal) };
        }
    }
    // A crossing is taken over a face only when clearly shallower: a face gives a steadier contact.
    const face_separation = best.separation;
    if (Vector.length(half) > 1e-6) for (0..3) |axis| {
        const crossed = Vector.cross3(half, box.axes[axis]);
        const length = Vector.length(crossed);
        if (length < 1e-6) continue;
        const unit = scale(crossed, 1 / length);
        const distance = dot(between, unit);
        const separation = @abs(distance) - box.reachAlong(unit) - radius;
        if (separation > best.separation and separation > face_separation + 1e-3) {
            best = .{ .separation = separation, .normal = if (distance < 0) scale(unit, -1) else unit, .face = null, .crossing = axis };
        }
    };
    if (best.separation >= margin) return null;
    if (best.face) |face| switch (core) {
        .segment => |segment| if (clipToFace(segment, radius, box, face, best.normal, margin)) |manifold| return manifold,
        .point => {},
    };
    var manifold: Manifold = .{ .normal = best.normal };
    if (best.crossing) |axis| {
        // Across an edge of the box: between the segment and that edge, at their nearest points.
        const segment = core.segment;
        const edge = box.supportEdge(axis, scale(best.normal, -1));
        const pair = closest.closestBetweenSegments(segment[0], segment[1], edge[0], edge[1]);
        manifold.points.append(.{ .position = scale(add(add(pair.on_first, scale(best.normal, radius)), pair.on_second), 0.5), .depth = -best.separation, .id = 0x40 | @as(u32, @intCast(axis)) }) catch unreachable;
        return manifold;
    }
    // One point: the core's deepest along the normal, grown by the radius to meet the box's surface.
    const deepest = switch (core) {
        .point => |point| point,
        .segment => |segment| if (dot(segment[0], best.normal) > dot(segment[1], best.normal)) segment[0] else segment[1],
    };
    const surface = add(deepest, scale(best.normal, radius));
    manifold.points.append(.{ .position = sub(surface, scale(best.normal, -best.separation / 2)), .depth = -best.separation, .id = 0 }) catch unreachable;
    return manifold;
}

const testing = std.testing;
const shapes = @import("../shapes.zig");

test "two spheres touch along the line between their centres, as deep as they overlap" {
    const manifold = collideRounded(.{ .point = .{ .x = 0, .y = 0, .z = 0 } }, 1, .{ .point = .{ .x = 1.5, .y = 0, .z = 0 } }, 1, 0).?;
    try testing.expectEqual(Vec3f{ .x = 1, .y = 0, .z = 0 }, manifold.normal);
    try testing.expectEqual(@as(usize, 1), manifold.points.len);
    // They overlap by 0.5, the point midway between their surfaces at x = 1 and 0.5.
    try testing.expectApproxEqAbs(@as(f32, 0.5), manifold.points.constSlice()[0].depth, 1e-6);
    try testing.expectApproxEqAbs(@as(f32, 0.75), manifold.points.constSlice()[0].position.x, 1e-6);
}

test "a capsule lying on another touches at both ends of where they overlap; crossed, at one point" {
    const lying = collideRounded(.{ .segment = .{ .{ .x = 0, .y = 0, .z = 0 }, .{ .x = 4, .y = 0, .z = 0 } } }, 0.5, .{ .segment = .{ .{ .x = 2, .y = 0.9, .z = 0 }, .{ .x = 6, .y = 0.9, .z = 0 } } }, 0.5, 0).?;
    try testing.expectEqual(@as(usize, 2), lying.points.len);
    try testing.expectApproxEqAbs(@as(f32, 2), lying.points.constSlice()[0].position.x, 1e-5);
    try testing.expectApproxEqAbs(@as(f32, 4), lying.points.constSlice()[1].position.x, 1e-5);
    for (lying.points.constSlice()) |point| try testing.expectApproxEqAbs(@as(f32, 0.1), point.depth, 1e-5);
    const crossed = collideRounded(.{ .segment = .{ .{ .x = -2, .y = 0, .z = 0 }, .{ .x = 2, .y = 0, .z = 0 } } }, 0.5, .{ .segment = .{ .{ .x = 0, .y = 0.9, .z = -2 }, .{ .x = 0, .y = 0.9, .z = 2 } } }, 0.5, 0).?;
    try testing.expectEqual(@as(usize, 1), crossed.points.len);
}

test "a capsule lying on a box's top touches at the two ends of what of it is over the top" {
    const box = shapes.Placed.place(.{ .shape = .{ .box = .{ .size = .{ .x = 2, .y = 2, .z = 2 } } } }, .{ .x = 0, .y = 0, .z = 0 }, .identity, null).box;
    // From x = -0.5 to 3, a radius of 0.5 sinking 0.1 into the top at y = 1: over the top from -0.5 to 1.
    const manifold = collideRoundedBox(.{ .segment = .{ .{ .x = -0.5, .y = 1.4, .z = 0 }, .{ .x = 3, .y = 1.4, .z = 0 } } }, 0.5, box, 0).?;
    try testing.expectEqual(Vec3f{ .x = 0, .y = -1, .z = 0 }, manifold.normal);
    try testing.expectEqual(@as(usize, 2), manifold.points.len);
    try testing.expectApproxEqAbs(@as(f32, -0.5), manifold.points.constSlice()[0].position.x, 1e-5);
    try testing.expectApproxEqAbs(@as(f32, 1), manifold.points.constSlice()[1].position.x, 1e-5);
    for (manifold.points.constSlice()) |point| try testing.expectApproxEqAbs(@as(f32, 0.1), point.depth, 1e-5);
    // Stood on its end, one point.
    const standing = collideRoundedBox(.{ .segment = .{ .{ .x = 0, .y = 1.4, .z = 0 }, .{ .x = 0, .y = 3, .z = 0 } } }, 0.5, box, 0).?;
    try testing.expectEqual(@as(usize, 1), standing.points.len);
}

test "a sphere whose centre is inside a box is pushed out through the nearest face" {
    const box = shapes.Placed.place(.{ .shape = .{ .box = .{ .size = .{ .x = 4, .y = 2, .z = 4 } } } }, .{ .x = 0, .y = 0, .z = 0 }, .identity, null).box;
    // 0.2 below the top: out through the top, as deep as 0.2 and its radius.
    const manifold = collideRoundedBox(.{ .point = .{ .x = 0.5, .y = 0.8, .z = 0 } }, 0.3, box, 0).?;
    try testing.expectEqual(Vec3f{ .x = 0, .y = -1, .z = 0 }, manifold.normal);
    try testing.expectApproxEqAbs(@as(f32, 0.5), manifold.points.constSlice()[0].depth, 1e-5);
}

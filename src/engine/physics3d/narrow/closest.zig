//! Closest points between the simple pieces shapes are made of — a point, a segment, a triangle, a box —
//! each exact, with the feature of a triangle the closest point is on: what contacts between rounded
//! shapes and meshes are measured by, and what GJK reduces its simplex with.

const std = @import("std");
const math = @import("math");

const Vec3f = math.Vec3f;
const Vector = math.Vector;
const Box = @import("../shapes.zig").Placed.Box;

const add = Vector.add;
const sub = Vector.sub;
const dot = Vector.dot;
const scale = Vector.mulScalar;

/// The point of the segment `a`–`b` nearest `p`, and its place along it: 0 at `a`, 1 at `b`. A segment
/// of no length is its one point.
pub fn closestOnSegment(p: Vec3f, a: Vec3f, b: Vec3f) struct { t: f32, point: Vec3f } {
    const ab = sub(b, a);
    const length_squared = dot(ab, ab);
    if (length_squared == 0) return .{ .t = 0, .point = a };
    const t = std.math.clamp(dot(sub(p, a), ab) / length_squared, 0, 1);
    return .{ .t = t, .point = add(a, scale(ab, t)) };
}

pub const SegmentPair = struct {
    /// Along the first segment, 0 at its start, and the point there.
    s: f32,
    on_first: Vec3f,
    /// Along the second.
    t: f32,
    on_second: Vec3f,
};

/// The nearest points of the segments `p1`–`q1` and `p2`–`q2`. Parallel segments overlapping along their
/// length have a run of nearest pairs: the one at the middle of the overlap on the first is given, so a
/// capsule lying along another touches it at the middle of where they meet. Ericson's, *Real-Time
/// Collision Detection* 5.1.9, with the parallel case so.
pub fn closestBetweenSegments(p1: Vec3f, q1: Vec3f, p2: Vec3f, q2: Vec3f) SegmentPair {
    const d1 = sub(q1, p1);
    const d2 = sub(q2, p2);
    const r = sub(p1, p2);
    const a = dot(d1, d1);
    const e = dot(d2, d2);
    const f = dot(d2, r);
    const tiny = 1e-12;
    var s: f32 = 0;
    var t: f32 = 0;
    if (a <= tiny and e <= tiny) {
        // Both points.
    } else if (a <= tiny) {
        t = std.math.clamp(f / e, 0, 1);
    } else {
        const c = dot(d1, r);
        if (e <= tiny) {
            s = std.math.clamp(-c / a, 0, 1);
        } else {
            const b = dot(d1, d2);
            const denominator = a * e - b * b;
            if (denominator > 1e-6 * a * e) {
                s = std.math.clamp((b * f - c * e) / denominator, 0, 1);
            } else {
                // Parallel: the middle of the first segment's run that the second's span covers, or
                // the end nearest it when they do not overlap.
                const from = std.math.clamp(-c / a, 0, 1);
                const to = std.math.clamp((b - c) / a, 0, 1);
                s = (from + to) / 2;
            }
            t = (b * s + f) / e;
            if (t < 0) {
                t = 0;
                s = std.math.clamp(-c / a, 0, 1);
            } else if (t > 1) {
                t = 1;
                s = std.math.clamp((b - c) / a, 0, 1);
            }
        }
    }
    return .{ .s = s, .on_first = add(p1, scale(d1, s)), .t = t, .on_second = add(p2, scale(d2, t)) };
}

/// Where on a triangle a point nearest something is: a corner, the edge from a corner to the next, or
/// the face — what decides whether a contact there is read as the face (`asset.CollisionMeshLayout`'s
/// edges).
pub const Feature = union(enum) {
    corner: u2,
    /// The edge from corner `i` to corner `(i + 1) % 3`.
    edge: u2,
    face,
};

pub const TrianglePoint = struct {
    point: Vec3f,
    /// The point as a weighting of the corners, summing to 1.
    weights: [3]f32,
    feature: Feature,
};

/// The point of the triangle `a`, `b`, `c` nearest `p`. Ericson's 5.1.5, by the Voronoi regions of the
/// corners, then the edges, then the face. A triangle with no area is nearest along its longest edge.
pub fn closestOnTriangle(p: Vec3f, a: Vec3f, b: Vec3f, c: Vec3f) TrianglePoint {
    const ab = sub(b, a);
    const ac = sub(c, a);
    const ap = sub(p, a);
    const d1 = dot(ab, ap);
    const d2 = dot(ac, ap);
    if (d1 <= 0 and d2 <= 0) return corner(a, 0);
    const bp = sub(p, b);
    const d3 = dot(ab, bp);
    const d4 = dot(ac, bp);
    if (d3 >= 0 and d4 <= d3) return corner(b, 1);
    const vc = d1 * d4 - d3 * d2;
    if (vc <= 0 and d1 >= 0 and d3 <= 0) {
        const v = d1 / (d1 - d3);
        return .{ .point = add(a, scale(ab, v)), .weights = .{ 1 - v, v, 0 }, .feature = .{ .edge = 0 } };
    }
    const cp = sub(p, c);
    const d5 = dot(ab, cp);
    const d6 = dot(ac, cp);
    if (d6 >= 0 and d5 <= d6) return corner(c, 2);
    const vb = d5 * d2 - d1 * d6;
    if (vb <= 0 and d2 >= 0 and d6 <= 0) {
        const w = d2 / (d2 - d6);
        return .{ .point = add(a, scale(ac, w)), .weights = .{ 1 - w, 0, w }, .feature = .{ .edge = 2 } };
    }
    const va = d3 * d6 - d5 * d4;
    if (va <= 0 and (d4 - d3) >= 0 and (d5 - d6) >= 0) {
        const w = (d4 - d3) / ((d4 - d3) + (d5 - d6));
        return .{ .point = add(b, scale(sub(c, b), w)), .weights = .{ 0, 1 - w, w }, .feature = .{ .edge = 1 } };
    }
    const total = va + vb + vc;
    if (!(total > 0)) {
        // No area: its corners on a line, nearest along whichever edge is.
        var best = closestOnSegment(p, a, b);
        var best_feature: TrianglePoint = .{ .point = best.point, .weights = .{ 1 - best.t, best.t, 0 }, .feature = .{ .edge = 0 } };
        const across = closestOnSegment(p, b, c);
        if (Vector.length(sub(p, across.point)) < Vector.length(sub(p, best.point))) {
            best = across;
            best_feature = .{ .point = across.point, .weights = .{ 0, 1 - across.t, across.t }, .feature = .{ .edge = 1 } };
        }
        const back = closestOnSegment(p, c, a);
        if (Vector.length(sub(p, back.point)) < Vector.length(sub(p, best.point))) {
            best_feature = .{ .point = back.point, .weights = .{ back.t, 0, 1 - back.t }, .feature = .{ .edge = 2 } };
        }
        return best_feature;
    }
    const v = vb / total;
    const w = vc / total;
    return .{ .point = add(a, add(scale(ab, v), scale(ac, w))), .weights = .{ 1 - v - w, v, w }, .feature = .face };
}

fn corner(point: Vec3f, index: u2) TrianglePoint {
    var weights: [3]f32 = .{ 0, 0, 0 };
    weights[index] = 1;
    return .{ .point = point, .weights = weights, .feature = .{ .corner = index } };
}

pub const SegmentTriangle = struct {
    /// Along the segment, 0 at its start, and the point there.
    t: f32,
    on_segment: Vec3f,
    on_triangle: TrianglePoint,
};

/// The nearest points of the segment `p`–`q` and the triangle `a`, `b`, `c`. A segment through the
/// triangle meets it where it crosses, at no distance.
pub fn closestSegmentTriangle(p: Vec3f, q: Vec3f, a: Vec3f, b: Vec3f, c: Vec3f) SegmentTriangle {
    const pq = sub(q, p);
    // Through the face: where the segment crosses the triangle's plane, if inside it.
    const normal = Vector.cross3(sub(b, a), sub(c, a));
    const denominator = dot(normal, pq);
    if (denominator != 0) {
        const t = dot(normal, sub(a, p)) / denominator;
        if (t >= 0 and t <= 1) {
            const crossing = add(p, scale(pq, t));
            const on = closestOnTriangle(crossing, a, b, c);
            if (on.feature == .face) return .{ .t = t, .on_segment = crossing, .on_triangle = on };
        }
    }
    // Otherwise an end against the triangle, or the segment against an edge.
    var best: SegmentTriangle = .{ .t = 0, .on_segment = p, .on_triangle = closestOnTriangle(p, a, b, c) };
    var best_distance = Vector.length(sub(best.on_segment, best.on_triangle.point));
    const end = closestOnTriangle(q, a, b, c);
    consider(&best, &best_distance, .{ .t = 1, .on_segment = q, .on_triangle = end });
    const corners = [3]Vec3f{ a, b, c };
    for (0..3) |edge| {
        const from = corners[edge];
        const to = corners[(edge + 1) % 3];
        const pair = closestBetweenSegments(p, q, from, to);
        var weights: [3]f32 = .{ 0, 0, 0 };
        weights[edge] = 1 - pair.t;
        weights[(edge + 1) % 3] = pair.t;
        const feature: Feature = if (pair.t == 0) .{ .corner = @intCast(edge) } else if (pair.t == 1) .{ .corner = @intCast((edge + 1) % 3) } else .{ .edge = @intCast(edge) };
        consider(&best, &best_distance, .{ .t = pair.s, .on_segment = pair.on_first, .on_triangle = .{ .point = pair.on_second, .weights = weights, .feature = feature } });
    }
    return best;
}

fn consider(best: *SegmentTriangle, best_distance: *f32, candidate: SegmentTriangle) void {
    const gap = Vector.length(sub(candidate.on_segment, candidate.on_triangle.point));
    if (gap < best_distance.*) {
        best.* = candidate;
        best_distance.* = gap;
    }
}

/// The point of the box nearest `p`: `p` itself when it is inside.
pub fn closestOnBox(p: Vec3f, box: Box) Vec3f {
    const offset = sub(p, box.center);
    var point = box.center;
    inline for (0..3) |axis| {
        const half = switch (axis) {
            0 => box.half_extents.x,
            1 => box.half_extents.y,
            else => box.half_extents.z,
        };
        const along = std.math.clamp(dot(offset, box.axes[axis]), -half, half);
        point = add(point, scale(box.axes[axis], along));
    }
    return point;
}

const testing = std.testing;

fn randomPoint(random: std.Random, spread: f32) Vec3f {
    return .{ .x = (random.float(f32) - 0.5) * spread, .y = (random.float(f32) - 0.5) * spread, .z = (random.float(f32) - 0.5) * spread };
}

fn distance(a: Vec3f, b: Vec3f) f32 {
    return Vector.length(sub(a, b));
}

/// The least distance between points of two shapes each sampled at `steps` along each of its
/// parameters: an upper bound on the true least, within the sampling's spacing of it.
fn searchSegments(p1: Vec3f, q1: Vec3f, p2: Vec3f, q2: Vec3f) f32 {
    const steps = 400;
    var best = std.math.inf(f32);
    for (0..steps + 1) |i| {
        const on_first = add(p1, scale(sub(q1, p1), @as(f32, @floatFromInt(i)) / steps));
        best = @min(best, distance(on_first, closestOnSegment(on_first, p2, q2).point));
    }
    return best;
}

test "two segments' nearest points are on them, and nothing on them is nearer" {
    var prng: std.Random.DefaultPrng = .init(1);
    const random = prng.random();
    for (0..300) |round| {
        const p1 = randomPoint(random, 4);
        var q1 = randomPoint(random, 4);
        const p2 = randomPoint(random, 4);
        var q2 = randomPoint(random, 4);
        // Now and then parallel, or one a point.
        if (round % 7 == 0) q2 = add(p2, scale(sub(q1, p1), 0.7));
        if (round % 11 == 0) q1 = p1;
        const pair = closestBetweenSegments(p1, q1, p2, q2);
        try testing.expect(pair.s >= 0 and pair.s <= 1 and pair.t >= 0 and pair.t <= 1);
        const found = distance(pair.on_first, pair.on_second);
        const searched = searchSegments(p1, q1, p2, q2);
        // Never farther than a sampled pair, and only nearer by the sampling's spacing.
        try testing.expect(found <= searched + 1e-4);
        try testing.expect(found >= searched - 0.03);
    }
}

test "parallel segments overlapping meet at the middle of where they overlap" {
    const pair = closestBetweenSegments(.{ .x = 0, .y = 0, .z = 0 }, .{ .x = 4, .y = 0, .z = 0 }, .{ .x = 2, .y = 1, .z = 0 }, .{ .x = 6, .y = 1, .z = 0 });
    // They overlap from x = 2 to 4: the first's point at 3.
    try testing.expectApproxEqAbs(@as(f32, 3), pair.on_first.x, 1e-5);
    try testing.expectApproxEqAbs(@as(f32, 3), pair.on_second.x, 1e-5);
    try testing.expectApproxEqAbs(@as(f32, 1), distance(pair.on_first, pair.on_second), 1e-5);
}

/// The least distance from `p` to the triangle by sampling its weights on a grid.
fn searchTriangle(p: Vec3f, a: Vec3f, b: Vec3f, c: Vec3f) f32 {
    const steps = 300;
    var best = std.math.inf(f32);
    for (0..steps + 1) |i| for (0..steps + 1 - i) |j| {
        const u = @as(f32, @floatFromInt(i)) / steps;
        const v = @as(f32, @floatFromInt(j)) / steps;
        const point = add(a, add(scale(sub(b, a), u), scale(sub(c, a), v)));
        best = @min(best, distance(p, point));
    };
    return best;
}

test "a point's nearest on a triangle is on it, nothing on it is nearer, and its feature is right" {
    var prng: std.Random.DefaultPrng = .init(2);
    const random = prng.random();
    for (0..150) |_| {
        const a = randomPoint(random, 4);
        const b = randomPoint(random, 4);
        const c = randomPoint(random, 4);
        const p = randomPoint(random, 6);
        const on = closestOnTriangle(p, a, b, c);
        const weighted = add(add(scale(a, on.weights[0]), scale(b, on.weights[1])), scale(c, on.weights[2]));
        try testing.expect(distance(weighted, on.point) < 1e-4);
        try testing.expectApproxEqAbs(@as(f32, 1), on.weights[0] + on.weights[1] + on.weights[2], 1e-5);
        const found = distance(p, on.point);
        const searched = searchTriangle(p, a, b, c);
        try testing.expect(found <= searched + 1e-4);
        try testing.expect(found >= searched - 0.03);
        // The feature names the weights that are not zero.
        switch (on.feature) {
            .corner => |index| try testing.expectEqual(@as(f32, 1), on.weights[index]),
            .edge => |index| try testing.expectEqual(@as(f32, 0), on.weights[(@as(usize, index) + 2) % 3]),
            .face => for (on.weights) |weight| try testing.expect(weight > 0),
        }
    }
}

test "a segment's nearest points to a triangle: through it at no distance, and none nearer otherwise" {
    var prng: std.Random.DefaultPrng = .init(3);
    const random = prng.random();
    for (0..150) |_| {
        const a = randomPoint(random, 4);
        const b = randomPoint(random, 4);
        const c = randomPoint(random, 4);
        const p = randomPoint(random, 6);
        const q = randomPoint(random, 6);
        const found = closestSegmentTriangle(p, q, a, b, c);
        const searched = blk: {
            const steps = 200;
            var best = std.math.inf(f32);
            for (0..steps + 1) |i| {
                const on = add(p, scale(sub(q, p), @as(f32, @floatFromInt(i)) / steps));
                best = @min(best, distance(on, closestOnTriangle(on, a, b, c).point));
            }
            break :blk best;
        };
        const gap = distance(found.on_segment, found.on_triangle.point);
        try testing.expect(gap <= searched + 1e-4);
        try testing.expect(gap >= searched - 0.05);
    }
    // Straight through the middle of a triangle in z = 0: they meet there.
    const through = closestSegmentTriangle(.{ .x = 0.2, .y = 0.2, .z = -1 }, .{ .x = 0.2, .y = 0.2, .z = 1 }, .{ .x = 0, .y = 0, .z = 0 }, .{ .x = 1, .y = 0, .z = 0 }, .{ .x = 0, .y = 1, .z = 0 });
    try testing.expectApproxEqAbs(@as(f32, 0.5), through.t, 1e-6);
    try testing.expect(through.on_triangle.feature == .face);
}

test "a box's nearest point to a point is the point inside it, and on its surface outside" {
    const box = @import("../shapes.zig").Placed.place(.{ .shape = .{ .box = .{ .size = .{ .x = 2, .y = 2, .z = 2 } } } }, .{ .x = 0, .y = 0, .z = 0 }, math.Quat.fromAxisAngle(.{ .x = 0, .y = 0, .z = 1 }, std.math.pi / 4.0), null).box;
    const inside: Vec3f = .{ .x = 0.3, .y = -0.2, .z = 0.5 };
    try testing.expect(distance(inside, closestOnBox(inside, box)) < 1e-6);
    // Turned an eighth about z, its corner along +x is √2 out: a point at x = 3 is nearest it.
    const nearest = closestOnBox(.{ .x = 3, .y = 0, .z = 0 }, box);
    try testing.expectApproxEqAbs(@sqrt(@as(f32, 2)), nearest.x, 1e-5);
    try testing.expectApproxEqAbs(@as(f32, 0), nearest.y, 1e-5);
}

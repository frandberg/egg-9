//! The distance between two convex cores by GJK (Gilbert, Johnson and Keerthi): the nearest point of the
//! two shapes' difference to the origin, found by a simplex of at most four of its points that moves
//! toward it, each new point the difference's farthest along the way back. What measures a rounded shape
//! — a sphere's point, a capsule's segment — against a box or a triangle while they are apart, and what
//! any convex core goes through without a closed form of its own.
//!
//! **Only the cores' distance, and whether they overlap.** How deep overlapping cores are is the narrow
//! phase's question, answered by separating axes on the pair; GJK says only that they
//! do.

const std = @import("std");
const math = @import("math");
const closest = @import("closest.zig");
const Box = @import("../shapes.zig").Placed.Box;

const Vec3f = math.Vec3f;
const Vector = math.Vector;

const add = Vector.add;
const sub = Vector.sub;
const dot = Vector.dot;
const scale = Vector.mulScalar;

/// A convex shape with no radius: what a rounded shape is grown from, and what a box or a triangle is.
pub const Core = union(enum) {
    point: Vec3f,
    segment: [2]Vec3f,
    triangle: [3]Vec3f,
    box: Box,

    /// The core's point farthest along `direction`; of several, the first.
    pub fn support(self: Core, direction: Vec3f) Vec3f {
        return switch (self) {
            .point => |point| point,
            .segment => |ends| if (dot(ends[1], direction) > dot(ends[0], direction)) ends[1] else ends[0],
            .triangle => |corners| blk: {
                var best = corners[0];
                for (corners[1..]) |corner| if (dot(corner, direction) > dot(best, direction)) {
                    best = corner;
                };
                break :blk best;
            },
            .box => |box| box.support(direction),
        };
    }

    /// A point of the core, to start from.
    fn anyPoint(self: Core) Vec3f {
        return switch (self) {
            .point => |point| point,
            .segment => |ends| ends[0],
            .triangle => |corners| corners[0],
            .box => |box| box.center,
        };
    }
};

pub const Distance = struct {
    /// Between the cores' nearest points; 0 when they overlap.
    distance: f32,
    /// The first core's point nearest the second, and the second's nearest the first. Where they
    /// overlap, points of each from the search's last step, which say nothing of where.
    on_first: Vec3f,
    on_second: Vec3f,
    overlap: bool,
};

/// One corner of the simplex: a point of the difference, and the two points of the cores it came from.
const Vertex = struct {
    w: Vec3f,
    a: Vec3f,
    b: Vec3f,
};

/// The most iterations before the nearest so far is taken: GJK converges in a few for these shapes, and
/// a degenerate one that does not still has its last answer.
const max_iterations = 32;

/// How near the origin the difference may come before the cores are taken to overlap — far below any
/// slop a contact allows.
const overlap_tolerance = 1e-10;

/// The distance between `first` and `second`.
pub fn measureDistance(first: Core, second: Core) Distance {
    var simplex: [4]Vertex = undefined;
    var count: usize = 0;
    const start_a = first.anyPoint();
    const start_b = second.anyPoint();
    var v = sub(start_a, start_b);
    var nearest: Reduced = .{ .v = v, .on_first = start_a, .on_second = start_b };
    var last_squared = std.math.inf(f32);
    for (0..max_iterations) |_| {
        const v_squared = dot(v, v);
        if (v_squared <= overlap_tolerance) return overlapping(nearest);
        const a = first.support(scale(v, -1));
        const b = second.support(v);
        const w = sub(a, b);
        // No point of the difference is nearer the origin along `v` than the simplex already is.
        if (v_squared - dot(v, w) <= 1e-6 * v_squared) break;
        // A point already in the simplex: no progress is left to make.
        var repeated = false;
        for (simplex[0..count]) |vertex| repeated = repeated or Vector.eql(vertex.w, w);
        if (repeated) break;
        simplex[count] = .{ .w = w, .a = a, .b = b };
        count += 1;
        const reduced = reduce(&simplex, &count) orelse return overlapping(nearest);
        // Rounding can stall a simplex short of the nearest point: it is done once it stops getting
        // nearer.
        const squared = dot(reduced.v, reduced.v);
        if (squared >= last_squared) break;
        last_squared = squared;
        nearest = reduced;
        v = reduced.v;
    }
    return .{ .distance = Vector.length(nearest.v), .on_first = nearest.on_first, .on_second = nearest.on_second, .overlap = false };
}

fn overlapping(nearest: Reduced) Distance {
    return .{ .distance = 0, .on_first = nearest.on_first, .on_second = nearest.on_second, .overlap = true };
}

/// The simplex's point nearest the origin, and the cores' points it weighs.
const Reduced = struct {
    v: Vec3f,
    on_first: Vec3f,
    on_second: Vec3f,
};

/// The simplex's point nearest the origin, the simplex cut down to the corners it lies between; `null`
/// when it holds the origin — the cores overlap.
fn reduce(simplex: *[4]Vertex, count: *usize) ?Reduced {
    const origin: Vec3f = .{ .x = 0, .y = 0, .z = 0 };
    switch (count.*) {
        1 => return weigh(simplex[0..1], &.{1}),
        2 => {
            const on = closest.closestOnSegment(origin, simplex[0].w, simplex[1].w);
            if (on.t == 0) return keep(simplex, count, &.{0}, &.{1});
            if (on.t == 1) return keep(simplex, count, &.{1}, &.{1});
            return weigh(simplex[0..2], &.{ 1 - on.t, on.t });
        },
        3 => {
            const on = closest.closestOnTriangle(origin, simplex[0].w, simplex[1].w, simplex[2].w);
            return switch (on.feature) {
                .corner => |index| keep(simplex, count, &.{index}, &.{1}),
                .edge => |index| keep(simplex, count, &.{ index, (@as(usize, index) + 1) % 3 }, &.{ on.weights[index], on.weights[(@as(usize, index) + 1) % 3] }),
                .face => weigh(simplex[0..3], &on.weights),
            };
        },
        4 => {
            // The origin inside the tetrahedron — on the inner side of every face — is an overlap; else
            // it is nearest a face it is outside of. A flat tetrahedron holds nothing: nearest whichever
            // face is.
            const faces = [4][3]usize{ .{ 0, 1, 2 }, .{ 0, 1, 3 }, .{ 0, 2, 3 }, .{ 1, 2, 3 } };
            const opposite = [4]usize{ 3, 2, 1, 0 };
            const p0 = simplex[0].w;
            const edges = [3]Vec3f{ sub(simplex[1].w, p0), sub(simplex[2].w, p0), sub(simplex[3].w, p0) };
            const volume = dot(Vector.cross3(edges[0], edges[1]), edges[2]);
            const size = @max(Vector.length(edges[0]), Vector.length(edges[1]), Vector.length(edges[2]));
            const flat = !(@abs(volume) > 1e-6 * size * size * size);
            var best: ?struct { face: usize, squared: f32 } = null;
            for (faces, opposite, 0..) |face, other, at| {
                const corner = simplex[face[0]].w;
                if (!flat) {
                    const normal = Vector.cross3(sub(simplex[face[1]].w, corner), sub(simplex[face[2]].w, corner));
                    const origin_side = dot(normal, sub(origin, corner));
                    const other_side = dot(normal, sub(simplex[other].w, corner));
                    if (origin_side * other_side >= 0) continue;
                }
                const point = closest.closestOnTriangle(origin, corner, simplex[face[1]].w, simplex[face[2]].w);
                const squared = dot(point.point, point.point);
                if (best == null or squared < best.?.squared) best = .{ .face = at, .squared = squared };
            }
            const found = best orelse return null;
            const face = faces[found.face];
            const kept = [3]Vertex{ simplex[face[0]], simplex[face[1]], simplex[face[2]] };
            simplex[0..3].* = kept;
            count.* = 3;
            return reduce(simplex, count);
        },
        else => unreachable,
    }
}

/// The simplex cut to `indices`, weighted by `weights`.
fn keep(simplex: *[4]Vertex, count: *usize, indices: []const usize, weights: []const f32) Reduced {
    var kept: [3]Vertex = undefined;
    for (indices, 0..) |index, at| kept[at] = simplex[index];
    for (kept[0..indices.len], 0..) |vertex, at| simplex[at] = vertex;
    count.* = indices.len;
    return weigh(simplex[0..indices.len], weights);
}

fn weigh(vertices: []const Vertex, weights: []const f32) Reduced {
    var v: Vec3f = .{ .x = 0, .y = 0, .z = 0 };
    var on_first = v;
    var on_second = v;
    for (vertices, weights) |vertex, weight| {
        v = add(v, scale(vertex.w, weight));
        on_first = add(on_first, scale(vertex.a, weight));
        on_second = add(on_second, scale(vertex.b, weight));
    }
    return .{ .v = v, .on_first = on_first, .on_second = on_second };
}

const testing = std.testing;
const shapes = @import("../shapes.zig");

fn randomPoint(random: std.Random, spread: f32) Vec3f {
    return .{ .x = (random.float(f32) - 0.5) * spread, .y = (random.float(f32) - 0.5) * spread, .z = (random.float(f32) - 0.5) * spread };
}

fn randomBox(random: std.Random, spread: f32) Box {
    return shapes.Placed.place(.{
        .shape = .{ .box = .{ .size = .{ .x = 0.2 + random.float(f32) * 2, .y = 0.2 + random.float(f32) * 2, .z = 0.2 + random.float(f32) * 2 } } },
    }, randomPoint(random, spread), math.Quat.fromAxisAngle(randomPoint(random, 1), random.float(f32) * 6), null).box;
}

/// An axis two boxes do not overlap along, or `null` when they overlap along all fifteen: each's three
/// face normals and the nine crossings of an edge of each.
fn areSeparated(first: Box, second: Box) ?Vec3f {
    var axes: [15]Vec3f = undefined;
    for (0..3) |i| {
        axes[i] = first.axes[i];
        axes[3 + i] = second.axes[i];
        for (0..3) |j| axes[6 + i * 3 + j] = Vector.cross3(first.axes[i], second.axes[j]);
    }
    const between = sub(second.center, first.center);
    for (axes) |axis| {
        const length = Vector.length(axis);
        if (length < 1e-6) continue;
        const unit = scale(axis, 1 / length);
        if (@abs(dot(between, unit)) > first.reachAlong(unit) + second.reachAlong(unit)) return unit;
    }
    return null;
}

fn isInBox(point: Vec3f, box: Box) bool {
    return Vector.length(sub(closest.closestOnBox(point, box), point)) < 1e-4;
}

test "a point against a box: GJK's distance is the nearest point's" {
    var prng: std.Random.DefaultPrng = .init(4);
    const random = prng.random();
    for (0..300) |_| {
        const box = randomBox(random, 2);
        const point = randomPoint(random, 8);
        const found = measureDistance(.{ .point = point }, .{ .box = box });
        const nearest = closest.closestOnBox(point, box);
        const exact = Vector.length(sub(point, nearest));
        if (exact < 1e-4) {
            try testing.expect(found.overlap);
            continue;
        }
        try testing.expect(!found.overlap);
        try testing.expectApproxEqAbs(exact, found.distance, 1e-4);
        try testing.expect(Vector.length(sub(found.on_second, nearest)) < 1e-3);
    }
}

test "two segments and a segment and a triangle: GJK's distance is the closed form's" {
    var prng: std.Random.DefaultPrng = .init(5);
    const random = prng.random();
    for (0..300) |_| {
        const p1 = randomPoint(random, 4);
        const q1 = randomPoint(random, 4);
        const p2 = randomPoint(random, 4);
        const q2 = randomPoint(random, 4);
        const pair = closest.closestBetweenSegments(p1, q1, p2, q2);
        const exact = Vector.length(sub(pair.on_first, pair.on_second));
        const found = measureDistance(.{ .segment = .{ p1, q1 } }, .{ .segment = .{ p2, q2 } });
        try testing.expectApproxEqAbs(exact, found.distance, 1e-4);

        const c = randomPoint(random, 4);
        const against = closest.closestSegmentTriangle(p1, q1, p2, q2, c);
        const triangle_exact = Vector.length(sub(against.on_segment, against.on_triangle.point));
        const triangle_found = measureDistance(.{ .segment = .{ p1, q1 } }, .{ .triangle = .{ p2, q2, c } });
        if (triangle_exact < 1e-4) {
            try testing.expect(triangle_found.overlap or triangle_found.distance < 1e-3);
        } else {
            try testing.expectApproxEqAbs(triangle_exact, triangle_found.distance, 1e-4);
        }
    }
}

test "two boxes: GJK's nearest points are in each, as far apart as it says, and no points of them are nearer" {
    var prng: std.Random.DefaultPrng = .init(6);
    const random = prng.random();
    for (0..200) |_| {
        const first = randomBox(random, 6);
        const second = randomBox(random, 6);
        const found = measureDistance(.{ .box = first }, .{ .box = second });
        try testing.expectEqual(areSeparated(first, second) == null, found.overlap);
        if (found.overlap) continue;
        try testing.expect(isInBox(found.on_first, first));
        try testing.expect(isInBox(found.on_second, second));
        try testing.expectApproxEqAbs(found.distance, Vector.length(sub(found.on_first, found.on_second)), 1e-4);
        // Tight: no corner of either is nearer the other than the distance found.
        for (first.corners()) |corner| try testing.expect(Vector.length(sub(corner, closest.closestOnBox(corner, second))) >= found.distance - 1e-4);
        for (second.corners()) |corner| try testing.expect(Vector.length(sub(corner, closest.closestOnBox(corner, first))) >= found.distance - 1e-4);
    }
}

test "touching, parallel and point-like cores are measured" {
    const unit = shapes.Placed.place(.{ .shape = .{ .box = .{} } }, .{ .x = 0, .y = 0, .z = 0 }, .identity, null).box;
    // A box resting exactly on another: touching, at no distance.
    const above = shapes.Placed.place(.{ .shape = .{ .box = .{} } }, .{ .x = 0.3, .y = 1, .z = 0.2 }, .identity, null).box;
    const touching = measureDistance(.{ .box = unit }, .{ .box = above });
    try testing.expect(touching.overlap or touching.distance < 1e-5);
    // A segment lying parallel to a face, a quarter above it.
    const lying = measureDistance(.{ .segment = .{ .{ .x = -2, .y = 0.75, .z = 0 }, .{ .x = 2, .y = 0.75, .z = 0 } } }, .{ .box = unit });
    try testing.expectApproxEqAbs(@as(f32, 0.25), lying.distance, 1e-5);
    // A segment of no length is its point.
    const dot_like = measureDistance(.{ .segment = .{ .{ .x = 0, .y = 3, .z = 0 }, .{ .x = 0, .y = 3, .z = 0 } } }, .{ .box = unit });
    try testing.expectApproxEqAbs(@as(f32, 2.5), dot_like.distance, 1e-5);
    // A box inside another overlaps.
    const small = shapes.Placed.place(.{ .shape = .{ .box = .{ .size = .{ .x = 0.2, .y = 0.2, .z = 0.2 } } } }, .{ .x = 0.1, .y = 0, .z = 0 }, .identity, null).box;
    try testing.expect(measureDistance(.{ .box = unit }, .{ .box = small }).overlap);
}

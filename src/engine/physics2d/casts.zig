//! Casts: how far a point or a shape can move along a straight line before it meets another shape,
//! and the surface it meets there. Pure geometry over placed shapes, as the narrow phase is; the
//! simulation's `castRay` and `castShape` run it against every body; `castPoint` is the bare ray.
//!
//! **Exact for motion without turning**: neither shape rotates during a cast. A ray is a circle of
//! radius zero, so it takes the circle's path with no case of its own.
//!
//! How each pair is swept: a circle against a circle is a ray against their summed radius; against a
//! box, a ray against the box rounded by the radius — two stretched boxes and four corner circles,
//! whose union that is. A box against a box is the separating axis test over time: on each of the four
//! axes the interval in which the projections overlap, and the first contact is the latest entry among
//! them. A box against a circle is the circle swept the other way. A polygon is the same as a box:
//! a circle against one is a ray against the polygon rounded by the radius — each edge pushed out by
//! it and a circle at each corner — and two polygons (or a polygon and a box) are the separating axis
//! test over time on every edge normal of both.

const std = @import("std");
const math = @import("math");
const shapes = @import("shapes.zig");
const narrow = @import("narrow.zig");

const Vec2f = math.Vec2f;
const Placed = shapes.Placed;
const add = math.Vector.add;
const sub = math.Vector.sub;
const dot = math.Vector.dot;
const scale = math.Vector.mulScalar;

/// Where a cast meets a shape.
pub const Cast = struct {
    /// How far along the motion, from 0 at its start to 1 at its end.
    fraction: f32,
    /// The surface's unit normal at the contact, pointing out of the shape met — back toward the
    /// mover. A cast that starts overlapping meets it at 0, along the way out (`narrow.collide`).
    normal: Vec2f,
};

/// Where `mover`, moved by `motion`, first meets `other`, which stays still; `null` if it never does
/// within the motion. **Overlapping at the start is a hit at 0**, its normal the way out; touching is
/// not overlapping, so a mover resting against a wall meets it at 0 moving in and not at all moving
/// away.
pub fn cast(mover: Placed, motion: Vec2f, other: Placed) ?Cast {
    if (narrow.collide(mover, other)) |overlap| return .{ .fraction = 0, .normal = scale(overlap.normal, -1) };
    return switch (mover) {
        .circle => |circle| sweepCircle(circle.center, circle.radius, motion, other),
        .box => switch (other) {
            .box => sweepBox(mover, motion, other),
            // The circle moving against the box the other way: the same contact, the surface's normal
            // turned to face this mover.
            .circle => |circle| flip(sweepCircle(circle.center, circle.radius, scale(motion, -1), mover)),
            .polygon => |polygon| sweepPolygon(mover.asPolygon().?, motion, polygon),
        },
        .polygon => |polygon| switch (other) {
            .circle => |circle| flip(sweepCircle(circle.center, circle.radius, scale(motion, -1), mover)),
            .box, .polygon => sweepPolygon(polygon, motion, other.asPolygon().?),
        },
    };
}

/// A ray from `origin` along `motion`, against `other`: `cast` of a point. One starting inside meets
/// it at 0, along the nearest way out.
pub fn castPoint(origin: Vec2f, motion: Vec2f, other: Placed) ?Cast {
    return cast(.fromPoint(origin), motion, other);
}

fn flip(found: ?Cast) ?Cast {
    const hit = found orelse return null;
    return .{ .fraction = hit.fraction, .normal = scale(hit.normal, -1) };
}

/// A circle swept along `motion` against `other`, assumed apart at the start.
fn sweepCircle(center: Vec2f, radius: f32, motion: Vec2f, other: Placed) ?Cast {
    switch (other) {
        .circle => |still| return castRayCircle(center, motion, still.center, still.radius + radius),
        .box => |box| {
            // Into the box's frame, where the rounded box is two stretched boxes and four corners.
            const local_origin = box.toLocal(sub(center, box.center));
            const local_motion = box.toLocal(motion);
            const half = box.half_extents;
            var best: ?Cast = null;
            best = pickEarlier(best, castRayBox(local_origin, local_motion, .{ .x = half.x + radius, .y = half.y }));
            best = pickEarlier(best, castRayBox(local_origin, local_motion, .{ .x = half.x, .y = half.y + radius }));
            if (radius > 0) for ([4][2]f32{ .{ 1, 1 }, .{ -1, 1 }, .{ -1, -1 }, .{ 1, -1 } }) |sign| {
                best = pickEarlier(best, castRayCircle(local_origin, local_motion, .{ .x = half.x * sign[0], .y = half.y * sign[1] }, radius));
            };
            const hit = best orelse return null;
            return .{ .fraction = hit.fraction, .normal = box.toWorld(hit.normal) };
        },
        .polygon => |polygon| {
            // A ray: the slab test over the polygon's own normals, as a point has no extent of its own.
            if (radius == 0) {
                var slabs: Slabs = .{};
                for (polygon.normals.constSlice()) |axis| {
                    const reach = polygon.project(axis);
                    const start = dot(center, axis) - (reach.min + reach.max) / 2;
                    if (!slabs.cross(start, dot(motion, axis), (reach.max - reach.min) / 2, axis)) return null;
                }
                return slabs.findHit();
            }
            // The polygon rounded by the radius: each edge pushed out along its normal, met square
            // on while the ray crosses it within the edge's length, and a circle at each corner.
            const points = polygon.points.constSlice();
            var best: ?Cast = null;
            for (points, polygon.normals.constSlice(), 0..) |p, n, i| {
                const q = points[(i + 1) % points.len];
                const toward = dot(motion, n);
                // Only an edge the motion moves into can be entered through.
                if (toward < 0) {
                    const fraction = (radius - dot(sub(center, p), n)) / toward;
                    if (fraction >= 0 and fraction <= 1) {
                        const at = add(center, scale(motion, fraction));
                        const edge = sub(q, p);
                        const t = dot(sub(at, p), edge);
                        if (t >= 0 and t <= dot(edge, edge)) best = pickEarlier(best, .{ .fraction = fraction, .normal = n });
                    }
                }
                best = pickEarlier(best, castRayCircle(center, motion, p, radius));
            }
            return best;
        },
    }
}

/// A polygon swept along `motion` against another, apart at the start: the slab test over every edge
/// normal of both, each slab the two polygons' projections overlapping — as `sweepBox` is for boxes.
fn sweepPolygon(mover: Placed.Polygon, motion: Vec2f, other: Placed.Polygon) ?Cast {
    var slabs: Slabs = .{};
    for ([2]Placed.Polygon{ mover, other }) |polygon| {
        for (polygon.normals.constSlice()) |axis| {
            const m = mover.project(axis);
            const o = other.project(axis);
            const start = (m.min + m.max) / 2 - (o.min + o.max) / 2;
            const reach = (m.max - m.min) / 2 + (o.max - o.min) / 2;
            if (!slabs.cross(start, dot(motion, axis), reach, axis)) return null;
        }
    }
    return slabs.findHit();
}

/// A ray against a circle it starts outside or on: the smaller root of `|origin + t·motion − center| =
/// radius`, if it lies within the motion and the ray is moving in.
fn castRayCircle(origin: Vec2f, motion: Vec2f, center: Vec2f, radius: f32) ?Cast {
    const from = sub(origin, center);
    const a = dot(motion, motion);
    const b = dot(from, motion);
    const c = dot(from, from) - radius * radius;
    // Moving away, or not at all: a ray that starts outside cannot come nearer.
    if (a == 0 or b >= 0) return null;
    const discriminant = b * b - a * c;
    if (discriminant < 0) return null;
    const fraction = @max(0, (-b - @sqrt(discriminant)) / a);
    if (fraction > 1) return null;
    const at = add(from, scale(motion, fraction));
    const length = @sqrt(dot(at, at));
    const normal = if (length > 0) scale(at, 1 / length) else scale(motion, -1 / @sqrt(a));
    return .{ .fraction = fraction, .normal = normal };
}

/// A ray against an axis-aligned box about the origin, `half` its half extents, that it starts outside
/// or on: the slab test over its two axes.
fn castRayBox(origin: Vec2f, motion: Vec2f, half: Vec2f) ?Cast {
    var slabs: Slabs = .{};
    if (!slabs.cross(origin.x, motion.x, half.x, .{ .x = 1, .y = 0 })) return null;
    if (!slabs.cross(origin.y, motion.y, half.y, .{ .x = 0, .y = 1 })) return null;
    return slabs.findHit();
}

/// A box swept along `motion` against another, both apart at the start: the slab test over the four
/// axes, each slab the two boxes' reach either side of the still one's center.
fn sweepBox(mover_shape: Placed, motion: Vec2f, other_shape: Placed) ?Cast {
    const mover = mover_shape.box;
    const other = other_shape.box;
    var slabs: Slabs = .{};
    for ([4]Vec2f{ mover.axes[0], mover.axes[1], other.axes[0], other.axes[1] }) |axis| {
        const reach = mover.reachAlong(axis) + other.reachAlong(axis);
        // The mover's center relative to the other's, along the axis: overlapping while within `reach`.
        if (!slabs.cross(dot(sub(mover.center, other.center), axis), dot(motion, axis), reach, axis)) return null;
    }
    return slabs.findHit();
}

/// The slab test's running answer over several axes: on each, when the moving point's projection
/// enters the slab and leaves it; they meet at the latest entry, if it comes before the earliest exit
/// and within the motion. The normal is the face entered last through.
const Slabs = struct {
    enter: f32 = -std.math.inf(f32),
    exit: f32 = std.math.inf(f32),
    normal: Vec2f = .{ .x = 0, .y = 0 },

    /// One slab: the point starts `start` from its middle along unit `axis`, moves `along` over the
    /// motion, and is inside while within `reach`. False when it can never be inside.
    fn cross(self: *Slabs, start: f32, along: f32, reach: f32, axis: Vec2f) bool {
        // Parallel to the slab's faces: inside throughout, or never.
        if (along == 0) return @abs(start) < reach;
        // Entering through the face the motion faces, leaving through the other — whose surface
        // faces back the way the point came.
        const face: f32 = if (along > 0) -1 else 1;
        const t_enter = (face * reach - start) / along;
        const t_exit = (-face * reach - start) / along;
        if (t_enter > self.enter) {
            self.enter = t_enter;
            self.normal = scale(axis, face);
        }
        self.exit = @min(self.exit, t_exit);
        return true;
    }

    /// Where the slabs meet, if they do within the motion. Strictly before the exit, so grazing an edge
    /// or a corner is not a hit — touching is not overlapping.
    fn findHit(self: Slabs) ?Cast {
        if (self.enter >= self.exit or self.exit <= 0 or self.enter > 1) return null;
        return .{ .fraction = @max(0, self.enter), .normal = self.normal };
    }
};

fn pickEarlier(best: ?Cast, candidate: ?Cast) ?Cast {
    const found = candidate orelse return best;
    const current = best orelse return found;
    return if (found.fraction < current.fraction) found else current;
}

const fixtures = @import("fixtures.zig");
const testCircle = fixtures.placedCircle;
const testBox = fixtures.placedBox;

fn expectCast(fraction: f32, normal: Vec2f, actual: ?Cast) !void {
    const hit = actual orelse return error.TestExpectedHit;
    try std.testing.expectApproxEqAbs(fraction, hit.fraction, 1e-5);
    try std.testing.expectApproxEqAbs(normal.x, hit.normal.x, 1e-5);
    try std.testing.expectApproxEqAbs(normal.y, hit.normal.y, 1e-5);
}

test "a ray meets a circle where it first crosses it, facing back along the radius" {
    // From (-5, 0) by 10 toward a unit circle at the origin: in at x = -1, a tenth of the way plus three.
    try expectCast(0.4, .{ .x = -1, .y = 0 }, castPoint(.{ .x = -5, .y = 0 }, .{ .x = 10, .y = 0 }, testCircle(0, 0, 1)));
    // Off-center by 0.6: the chord's near end is at x = -0.8, normal (-0.8, 0.6).
    try expectCast(0.42, .{ .x = -0.8, .y = 0.6 }, castPoint(.{ .x = -5, .y = 0.6 }, .{ .x = 10, .y = 0 }, testCircle(0, 0, 1)));
    // Too short, passing beside, and moving away: nothing.
    try std.testing.expectEqual(@as(?Cast, null), castPoint(.{ .x = -5, .y = 0 }, .{ .x = 3, .y = 0 }, testCircle(0, 0, 1)));
    try std.testing.expectEqual(@as(?Cast, null), castPoint(.{ .x = -5, .y = 1.5 }, .{ .x = 10, .y = 0 }, testCircle(0, 0, 1)));
    try std.testing.expectEqual(@as(?Cast, null), castPoint(.{ .x = -5, .y = 0 }, .{ .x = -10, .y = 0 }, testCircle(0, 0, 1)));
}

test "a ray meets a box through the face it enters by, in the box's own frame" {
    // Straight down onto a 2x1 box's top at y = 0.5, from y = 4: 3.5 of 7.
    try expectCast(0.5, .{ .x = 0, .y = 1 }, castPoint(.{ .x = 0.9, .y = 4 }, .{ .x = 0, .y = -7 }, testBox(0, 0, 2, 1, 0)));
    // Diagonally into the left face (x = -1) at y = 0.25: from (-3, 2.25) by (4, -4), half way.
    try expectCast(0.5, .{ .x = -1, .y = 0 }, castPoint(.{ .x = -3, .y = 2.25 }, .{ .x = 4, .y = -4 }, testBox(0, 0, 2, 1, 0)));
    // The same box turned a quarter: its long side is upright, so the top is at y = 1 and faces +y.
    try expectCast(3.0 / 7.0, .{ .x = 0, .y = 1 }, castPoint(.{ .x = 0, .y = 4 }, .{ .x = 0, .y = -7 }, testBox(0, 0, 2, 1, std.math.pi / 2.0)));
    // Beside the turned box, where the unturned one would have been.
    try std.testing.expectEqual(@as(?Cast, null), castPoint(.{ .x = 0.9, .y = 4 }, .{ .x = 0, .y = -7 }, testBox(0, 0, 2, 1, std.math.pi / 2.0)));
    // Along the top face exactly, grazing: touching is not a hit.
    try std.testing.expectEqual(@as(?Cast, null), castPoint(.{ .x = -3, .y = 0.5 }, .{ .x = 6, .y = 0 }, testBox(0, 0, 2, 1, 0)));
}

test "a cast that starts inside meets at 0, along the way out" {
    try expectCast(0, .{ .x = 0, .y = 1 }, castPoint(.{ .x = 0, .y = 0.4 }, .{ .x = 5, .y = 0 }, testBox(0, 0, 2, 1, 0)));
    try expectCast(0, .{ .x = 1, .y = 0 }, cast(testCircle(1.5, 0, 1), .{ .x = 0, .y = 5 }, testCircle(0, 0, 1)));
    // Touching is not inside: moving away from a touch never meets it, moving into one meets it at 0.
    try std.testing.expectEqual(@as(?Cast, null), cast(testCircle(2, 0, 1), .{ .x = 1, .y = 0 }, testCircle(0, 0, 1)));
    try expectCast(0, .{ .x = 1, .y = 0 }, cast(testCircle(2, 0, 1), .{ .x = -1, .y = 0 }, testCircle(0, 0, 1)));
}

test "a circle swept against a circle meets it at their summed radius" {
    // Radii 1 and 0.5, centers 6 apart along x, moving 6: contact when 1.5 apart, at 4.5 of 6.
    try expectCast(0.75, .{ .x = 1, .y = 0 }, cast(testCircle(6, 0, 0.5), .{ .x = -6, .y = 0 }, testCircle(0, 0, 1)));
}

test "a circle swept against a box meets a face square on, and a corner round" {
    // Falling onto the top (y = 0.5) of a 2x1 box: the center stops 0.25 above it, at y = 0.75, 3.25
    // of 6.5.
    try expectCast(0.5, .{ .x = 0, .y = 1 }, cast(testCircle(0.5, 4, 0.25), .{ .x = 0, .y = -6.5 }, testBox(0, 0, 2, 1, 0)));
    // Falling past the corner (1, 0.5) 0.15 to its right with radius 0.25: it clips the corner, where
    // the center is 0.25 from it — 0.2 above, so at y = 0.7 — and the normal is (0.15, 0.2) / 0.25.
    try expectCast((4 - 0.7) / 6.5, .{ .x = 0.6, .y = 0.8 }, cast(testCircle(1.15, 4, 0.25), .{ .x = 0, .y = -6.5 }, testBox(0, 0, 2, 1, 0)));
    // Cutting diagonally past the corner along x + y = 1.94: through the square corner of the box
    // grown by the radius, at (1.22, 0.72), but 0.311 from the box's corner (1, 0.5) at its nearest —
    // outside the rounding. A test against the grown box alone would hit here.
    try std.testing.expectEqual(@as(?Cast, null), cast(testCircle(-1.78, 3.72, 0.25), .{ .x = 6, .y = -6 }, testBox(0, 0, 2, 1, 0)));
}

test "a box swept against a box meets on the axis it reaches last" {
    // A unit box falling onto a wide floor whose top is y = 0: its bottom (y − 0.5) reaches 0 at y = 0.5,
    // 3.5 of 7.
    try expectCast(0.5, .{ .x = 0, .y = 1 }, cast(testBox(0, 4, 1, 1, 0), .{ .x = 0, .y = -7 }, testBox(0, -1, 20, 2, 0)));
    // Sliding diagonally toward a wall's left face (x = 2.5): along x the faces meet when the mover's
    // center is at 2, 2 of 4; along y they overlap throughout — so x decides, and the wall faces −x.
    try expectCast(0.5, .{ .x = -1, .y = 0 }, cast(testBox(0, 0, 1, 1, 0), .{ .x = 4, .y = 1 }, testBox(3, 0, 1, 6, 0)));
    // Rising past a block's corner: overlapping along y at the start, but out of it at 0.4 / 1.5 =
    // 0.27, before x overlaps at 2 / 6 = 0.33.
    try std.testing.expectEqual(@as(?Cast, null), cast(testBox(-3, 0.6, 1, 1, 0), .{ .x = 6, .y = 1.5 }, testBox(0, 0, 1, 1, 0)));
    // A diamond falling past a square's top-left corner (0.1, 0.5) meets it on its own lower-right
    // face, whose outward normal is (1, −1)/sqrt(2), half a unit from its center: the corner is on that
    // face when ((0.1, 0.5) − (0, cy))·(1, −1)/sqrt(2) = 0.5, at cy = 0.4 + sqrt(0.5), so 4 − cy of 4.
    // The square's own axes alone put the contact earlier, when the diamond's tip passes y = 0.5 —
    // beside the square, not over it.
    const diamond = testBox(0, 4, 1, 1, std.math.pi / 4.0);
    try expectCast((4.0 - (0.4 + std.math.sqrt1_2)) / 4.0, .{ .x = -std.math.sqrt1_2, .y = std.math.sqrt1_2 }, cast(diamond, .{ .x = 0, .y = -4 }, testBox(0.6, 0, 1, 1, 0)));
    // The same contact the other way up: a square falling onto a still diamond meets it when its
    // bottom-left corner (0.1, cy − 0.5) reaches the diamond's upper-right face, at cy = 0.4 + sqrt(0.5)
    // again — so each box's axes are needed, the mover's and the still one's.
    try expectCast((4.0 - (0.4 + std.math.sqrt1_2)) / 4.0, .{ .x = std.math.sqrt1_2, .y = std.math.sqrt1_2 }, cast(testBox(0.6, 4, 1, 1, 0), .{ .x = 0, .y = -4 }, testBox(0, 0, 1, 1, std.math.pi / 4.0)));
}

test "a box swept against a circle is the circle swept back" {
    // A unit box moving right toward a circle of radius 0.5 at x = 3: its right face (x + 0.5) meets
    // the circle's left (2.5) at x = 2, 2 of 4, and the circle faces −x.
    try expectCast(0.5, .{ .x = -1, .y = 0 }, cast(testBox(0, 0, 1, 1, 0), .{ .x = 4, .y = 0 }, testCircle(3, 0, 0.5)));
}

const testHexagon = fixtures.placedHexagon;
const testPolygon = fixtures.placedPolygon;
const half_root3: f32 = @sqrt(3.0) / 2.0;

test "a circle swept against a hexagon meets an edge square on, and a corner round" {
    // Falling onto the top edge (y = sqrt(3)/2) of a radius-1 hexagon: the center stops 0.25 above it.
    try expectCast((4 - (half_root3 + 0.25)) / 4, .{ .x = 0, .y = 1 }, cast(testCircle(0.2, 4, 0.25), .{ .x = 0, .y = -4 }, testHexagon(0, 0, 1)));
    // Moving left at the height of the right corner (1, 0): it meets the corner, 0.25 out along x.
    try expectCast((4.0 - 1.25) / 4.0, .{ .x = 1, .y = 0 }, cast(testCircle(4, 0, 0.25), .{ .x = -4, .y = 0 }, testHexagon(0, 0, 1)));
    // Passing above the top edge by more than the radius: nothing.
    try std.testing.expectEqual(@as(?Cast, null), cast(testCircle(-4, half_root3 + 0.3, 0.25), .{ .x = 8, .y = 0 }, testHexagon(0, 0, 1)));
}

test "a ray meets a hexagon through the edge it enters by" {
    // Up from below into the bottom edge at y = −sqrt(3)/2.
    try expectCast((4 - half_root3) / 8, .{ .x = 0, .y = -1 }, castPoint(.{ .x = 0.3, .y = -4 }, .{ .x = 0, .y = 8 }, testHexagon(0, 0, 1)));
    // Beside it: x = 1.1 is past the right corner.
    try std.testing.expectEqual(@as(?Cast, null), castPoint(.{ .x = 1.1, .y = -4 }, .{ .x = 0, .y = 8 }, testHexagon(0, 0, 1)));
}

test "a polygon of a box's corners sweeps as the box itself does" {
    const corners = fixtures.rectangleCorners(1, 1);
    const cases = [_]struct { from: Vec2f, motion: Vec2f, other: Placed }{
        .{ .from = .{ .x = 0, .y = 4 }, .motion = .{ .x = 0, .y = -7 }, .other = testBox(0, -1, 20, 2, 0) },
        .{ .from = .{ .x = 0, .y = 0 }, .motion = .{ .x = 4, .y = 1 }, .other = testBox(3, 0, 1, 6, 0) },
        .{ .from = .{ .x = -3, .y = 0.6 }, .motion = .{ .x = 6, .y = 1.5 }, .other = testBox(0, 0, 1, 1, 0) },
        .{ .from = .{ .x = 0.6, .y = 4 }, .motion = .{ .x = 0, .y = -4 }, .other = testBox(0, 0, 1, 1, std.math.pi / 4.0) },
    };
    for (cases) |case| {
        const want = cast(testBox(case.from.x, case.from.y, 1, 1, 0), case.motion, case.other);
        const got = cast(testPolygon(case.from.x, case.from.y, &corners, 0), case.motion, case.other);
        try std.testing.expectEqual(want == null, got == null);
        const w = want orelse continue;
        try expectCast(w.fraction, w.normal, got);
    }
}

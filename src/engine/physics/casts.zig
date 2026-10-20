//! Casts: how far a point or a shape can move along a straight line before it meets another shape,
//! and the surface it meets there. Pure geometry over placed shapes, as the narrow phase is; the
//! world's `castRay` and `castShape` run it against every body.
//!
//! **A ray is a circle of radius zero.** Every cast is a sweep of the moving shape against the still
//! one, and a ray is the sweep of a point, so it takes the circle's path with no case of its own.
//!
//! **Exact for motion without turning.** A circle swept against a circle is a ray against their summed
//! radius; against a box, a ray against the box rounded by the radius — two stretched boxes and four
//! corner circles, whose union that is. A box swept against a box is the separating axis test over
//! time: on each of the four axes the interval in which the projections overlap, and the first contact
//! is the latest entry among them. A box against a circle is the circle swept the other way.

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
        },
    };
}

/// A ray from `origin` along `motion`, against `other`: `cast` of a point. One starting inside meets
/// it at 0, along the nearest way out.
pub fn castRay(origin: Vec2f, motion: Vec2f, other: Placed) ?Cast {
    return cast(.{ .circle = .{ .center = origin, .radius = 0 } }, motion, other);
}

fn flip(found: ?Cast) ?Cast {
    const hit = found orelse return null;
    return .{ .fraction = hit.fraction, .normal = scale(hit.normal, -1) };
}

/// A circle swept along `motion` against `other`, assumed apart at the start.
fn sweepCircle(center: Vec2f, radius: f32, motion: Vec2f, other: Placed) ?Cast {
    switch (other) {
        .circle => |still| return rayCircle(center, motion, still.center, still.radius + radius),
        .box => |box| {
            // Into the box's frame, where the rounded box is two stretched boxes and four corners.
            const local_origin = toLocal(box, sub(center, box.center));
            const local_motion = toLocal(box, motion);
            const half = box.half_extents;
            var best: ?Cast = null;
            best = earlier(best, raySlabs(local_origin, local_motion, .{ .x = half.x + radius, .y = half.y }));
            best = earlier(best, raySlabs(local_origin, local_motion, .{ .x = half.x, .y = half.y + radius }));
            if (radius > 0) for ([4][2]f32{ .{ 1, 1 }, .{ -1, 1 }, .{ -1, -1 }, .{ 1, -1 } }) |sign| {
                best = earlier(best, rayCircle(local_origin, local_motion, .{ .x = half.x * sign[0], .y = half.y * sign[1] }, radius));
            };
            const hit = best orelse return null;
            return .{ .fraction = hit.fraction, .normal = toWorld(box, hit.normal) };
        },
    }
}

/// A ray against a circle it starts outside or on: the smaller root of `|origin + t·motion − centre| =
/// radius`, if it lies within the motion and the ray is moving in.
fn rayCircle(origin: Vec2f, motion: Vec2f, center: Vec2f, radius: f32) ?Cast {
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
/// or on: the slabs' latest entry, if it comes before their earliest exit and within the motion. The
/// normal is the face entered through.
fn raySlabs(origin: Vec2f, motion: Vec2f, half: Vec2f) ?Cast {
    var enter: f32 = -std.math.inf(f32);
    var exit: f32 = std.math.inf(f32);
    var normal: Vec2f = .{ .x = 0, .y = 0 };
    const origins = [2]f32{ origin.x, origin.y };
    const motions = [2]f32{ motion.x, motion.y };
    const halves = [2]f32{ half.x, half.y };
    for (origins, motions, halves, 0..) |start, along, extent, axis| {
        if (along == 0) {
            // Parallel to this pair of faces: inside the slab throughout, or never in it.
            if (@abs(start) >= extent) return null;
            continue;
        }
        // Entering through the face the ray faces, leaving through the other.
        const face: f32 = if (along > 0) -1 else 1;
        const t_enter = (face * extent - start) / along;
        const t_exit = (-face * extent - start) / along;
        if (t_enter > enter) {
            enter = t_enter;
            normal = if (axis == 0) .{ .x = face, .y = 0 } else .{ .x = 0, .y = face };
        }
        exit = @min(exit, t_exit);
    }
    // Strictly before the exit, so grazing an edge or a corner is not a hit — touching is not
    // overlapping.
    if (enter >= exit or exit <= 0 or enter > 1) return null;
    return .{ .fraction = @max(0, enter), .normal = normal };
}

/// A box swept along `motion` against another, both apart at the start: over each of the four axes,
/// when the projections begin and stop overlapping; they meet at the latest beginning, if it comes
/// before the earliest end.
fn sweepBox(mover_shape: Placed, motion: Vec2f, other_shape: Placed) ?Cast {
    const mover = mover_shape.box;
    const other = other_shape.box;
    const axes = [4]Vec2f{ mover.axes[0], mover.axes[1], other.axes[0], other.axes[1] };
    var enter: f32 = -std.math.inf(f32);
    var exit: f32 = std.math.inf(f32);
    var normal: Vec2f = .{ .x = 0, .y = 0 };
    for (axes) |axis| {
        const reach = mover.half_extents.x * @abs(dot(mover.axes[0], axis)) + mover.half_extents.y * @abs(dot(mover.axes[1], axis)) +
            other.half_extents.x * @abs(dot(other.axes[0], axis)) + other.half_extents.y * @abs(dot(other.axes[1], axis));
        // The mover's centre relative to the other's, along the axis: overlapping while within `reach`.
        const start = dot(sub(mover.center, other.center), axis);
        const along = dot(motion, axis);
        if (along == 0) {
            if (@abs(start) >= reach) return null;
            continue;
        }
        const face: f32 = if (along > 0) -1 else 1;
        const t_enter = (face * reach - start) / along;
        const t_exit = (-face * reach - start) / along;
        if (t_enter > enter) {
            enter = t_enter;
            // The other's surface faces the side the mover arrives from.
            normal = scale(axis, face);
        }
        exit = @min(exit, t_exit);
    }
    if (enter >= exit or exit <= 0 or enter > 1) return null;
    return .{ .fraction = @max(0, enter), .normal = normal };
}

fn earlier(best: ?Cast, candidate: ?Cast) ?Cast {
    const found = candidate orelse return best;
    const current = best orelse return found;
    return if (found.fraction < current.fraction) found else current;
}

fn toLocal(box: anytype, v: Vec2f) Vec2f {
    return .{ .x = dot(v, box.axes[0]), .y = dot(v, box.axes[1]) };
}

fn toWorld(box: anytype, v: Vec2f) Vec2f {
    return add(scale(box.axes[0], v.x), scale(box.axes[1], v.y));
}

fn testCircle(x: f32, y: f32, radius: f32) Placed {
    return Placed.place(.{ .shape = .{ .circle = .{ .radius = radius } } }, .{ .x = x, .y = y }, 0);
}

fn testBox(x: f32, y: f32, half_x: f32, half_y: f32, rotation: f32) Placed {
    return Placed.place(.{ .shape = .{ .box = .{ .half_extents = .{ .x = half_x, .y = half_y } } } }, .{ .x = x, .y = y }, rotation);
}

fn expectCast(fraction: f32, normal: Vec2f, actual: ?Cast) !void {
    const hit = actual orelse return error.TestExpectedHit;
    try std.testing.expectApproxEqAbs(fraction, hit.fraction, 1e-5);
    try std.testing.expectApproxEqAbs(normal.x, hit.normal.x, 1e-5);
    try std.testing.expectApproxEqAbs(normal.y, hit.normal.y, 1e-5);
}

test "a ray meets a circle where it first crosses it, facing back along the radius" {
    // From (-5, 0) by 10 toward a unit circle at the origin: in at x = -1, a tenth of the way plus three.
    try expectCast(0.4, .{ .x = -1, .y = 0 }, castRay(.{ .x = -5, .y = 0 }, .{ .x = 10, .y = 0 }, testCircle(0, 0, 1)));
    // Off-centre by 0.6: the chord's near end is at x = -0.8, normal (-0.8, 0.6).
    try expectCast(0.42, .{ .x = -0.8, .y = 0.6 }, castRay(.{ .x = -5, .y = 0.6 }, .{ .x = 10, .y = 0 }, testCircle(0, 0, 1)));
    // Too short, passing beside, and moving away: nothing.
    try std.testing.expectEqual(@as(?Cast, null), castRay(.{ .x = -5, .y = 0 }, .{ .x = 3, .y = 0 }, testCircle(0, 0, 1)));
    try std.testing.expectEqual(@as(?Cast, null), castRay(.{ .x = -5, .y = 1.5 }, .{ .x = 10, .y = 0 }, testCircle(0, 0, 1)));
    try std.testing.expectEqual(@as(?Cast, null), castRay(.{ .x = -5, .y = 0 }, .{ .x = -10, .y = 0 }, testCircle(0, 0, 1)));
}

test "a ray meets a box through the face it enters by, in the box's own frame" {
    // Straight down onto a 2x1 box's top at y = 0.5, from y = 4: 3.5 of 7.
    try expectCast(0.5, .{ .x = 0, .y = 1 }, castRay(.{ .x = 0.9, .y = 4 }, .{ .x = 0, .y = -7 }, testBox(0, 0, 1, 0.5, 0)));
    // Diagonally into the left face (x = -1) at y = 0.25: from (-3, 2.25) by (4, -4), half way.
    try expectCast(0.5, .{ .x = -1, .y = 0 }, castRay(.{ .x = -3, .y = 2.25 }, .{ .x = 4, .y = -4 }, testBox(0, 0, 1, 0.5, 0)));
    // The same box turned a quarter: its long side is upright, so the top is at y = 1 and faces +y.
    try expectCast(3.0 / 7.0, .{ .x = 0, .y = 1 }, castRay(.{ .x = 0, .y = 4 }, .{ .x = 0, .y = -7 }, testBox(0, 0, 1, 0.5, std.math.pi / 2.0)));
    // Beside the turned box, where the unturned one would have been.
    try std.testing.expectEqual(@as(?Cast, null), castRay(.{ .x = 0.9, .y = 4 }, .{ .x = 0, .y = -7 }, testBox(0, 0, 1, 0.5, std.math.pi / 2.0)));
    // Along the top face exactly, grazing: touching is not a hit.
    try std.testing.expectEqual(@as(?Cast, null), castRay(.{ .x = -3, .y = 0.5 }, .{ .x = 6, .y = 0 }, testBox(0, 0, 1, 0.5, 0)));
}

test "a cast that starts inside meets at 0, along the way out" {
    try expectCast(0, .{ .x = 0, .y = 1 }, castRay(.{ .x = 0, .y = 0.4 }, .{ .x = 5, .y = 0 }, testBox(0, 0, 1, 0.5, 0)));
    try expectCast(0, .{ .x = 1, .y = 0 }, cast(testCircle(1.5, 0, 1), .{ .x = 0, .y = 5 }, testCircle(0, 0, 1)));
    // Touching is not inside: moving away from a touch never meets it, moving into one meets it at 0.
    try std.testing.expectEqual(@as(?Cast, null), cast(testCircle(2, 0, 1), .{ .x = 1, .y = 0 }, testCircle(0, 0, 1)));
    try expectCast(0, .{ .x = 1, .y = 0 }, cast(testCircle(2, 0, 1), .{ .x = -1, .y = 0 }, testCircle(0, 0, 1)));
}

test "a circle swept against a circle meets it at their summed radius" {
    // Radii 1 and 0.5, centres 6 apart along x, moving 6: contact when 1.5 apart, at 4.5 of 6.
    try expectCast(0.75, .{ .x = 1, .y = 0 }, cast(testCircle(6, 0, 0.5), .{ .x = -6, .y = 0 }, testCircle(0, 0, 1)));
}

test "a circle swept against a box meets a face square on, and a corner round" {
    // Falling onto the top (y = 0.5) of a 2x1 box: the centre stops 0.25 above it, at y = 0.75, 3.25
    // of 6.5.
    try expectCast(0.5, .{ .x = 0, .y = 1 }, cast(testCircle(0.5, 4, 0.25), .{ .x = 0, .y = -6.5 }, testBox(0, 0, 1, 0.5, 0)));
    // Falling past the corner (1, 0.5) 0.15 to its right with radius 0.25: it clips the corner, where
    // the centre is 0.25 from it — 0.2 above, so at y = 0.7 — and the normal is (0.15, 0.2) / 0.25.
    try expectCast((4 - 0.7) / 6.5, .{ .x = 0.6, .y = 0.8 }, cast(testCircle(1.15, 4, 0.25), .{ .x = 0, .y = -6.5 }, testBox(0, 0, 1, 0.5, 0)));
    // Cutting diagonally past the corner along x + y = 1.94: through the square corner of the box
    // grown by the radius, at (1.22, 0.72), but 0.311 from the box's corner (1, 0.5) at its nearest —
    // outside the rounding. A test against the grown box alone would hit here.
    try std.testing.expectEqual(@as(?Cast, null), cast(testCircle(-1.78, 3.72, 0.25), .{ .x = 6, .y = -6 }, testBox(0, 0, 1, 0.5, 0)));
}

test "a box swept against a box meets on the axis it reaches last" {
    // A unit box falling onto a wide floor whose top is y = 0: its bottom (y − 0.5) reaches 0 at y = 0.5,
    // 3.5 of 7.
    try expectCast(0.5, .{ .x = 0, .y = 1 }, cast(testBox(0, 4, 0.5, 0.5, 0), .{ .x = 0, .y = -7 }, testBox(0, -1, 10, 1, 0)));
    // Sliding diagonally toward a wall's left face (x = 2.5): along x the faces meet when the mover's
    // centre is at 2, 2 of 4; along y they overlap throughout — so x decides, and the wall faces −x.
    try expectCast(0.5, .{ .x = -1, .y = 0 }, cast(testBox(0, 0, 0.5, 0.5, 0), .{ .x = 4, .y = 1 }, testBox(3, 0, 0.5, 3, 0)));
    // Rising past a block's corner: overlapping along y at the start, but out of it at 0.4 / 1.5 =
    // 0.27, before x overlaps at 2 / 6 = 0.33.
    try std.testing.expectEqual(@as(?Cast, null), cast(testBox(-3, 0.6, 0.5, 0.5, 0), .{ .x = 6, .y = 1.5 }, testBox(0, 0, 0.5, 0.5, 0)));
    // A diamond falling past a square's top-left corner (0.1, 0.5) meets it on its own lower-right
    // face, whose outward normal is (1, −1)/sqrt(2), half a unit from its centre: the corner is on that
    // face when ((0.1, 0.5) − (0, cy))·(1, −1)/sqrt(2) = 0.5, at cy = 0.4 + sqrt(0.5), so 4 − cy of 4.
    // The square's own axes alone put the contact earlier, when the diamond's tip passes y = 0.5 —
    // beside the square, not over it.
    const diamond = testBox(0, 4, 0.5, 0.5, std.math.pi / 4.0);
    try expectCast((4.0 - (0.4 + std.math.sqrt1_2)) / 4.0, .{ .x = -std.math.sqrt1_2, .y = std.math.sqrt1_2 }, cast(diamond, .{ .x = 0, .y = -4 }, testBox(0.6, 0, 0.5, 0.5, 0)));
    // The same contact the other way up: a square falling onto a still diamond meets it when its
    // bottom-left corner (0.1, cy − 0.5) reaches the diamond's upper-right face, at cy = 0.4 + sqrt(0.5)
    // again — so each box's axes are needed, the mover's and the still one's.
    try expectCast((4.0 - (0.4 + std.math.sqrt1_2)) / 4.0, .{ .x = std.math.sqrt1_2, .y = std.math.sqrt1_2 }, cast(testBox(0.6, 4, 0.5, 0.5, 0), .{ .x = 0, .y = -4 }, testBox(0, 0, 0.5, 0.5, std.math.pi / 4.0)));
}

test "a box swept against a circle is the circle swept back" {
    // A unit box moving right toward a circle of radius 0.5 at x = 3: its right face (x + 0.5) meets
    // the circle's left (2.5) at x = 2, 2 of 4, and the circle faces −x.
    try expectCast(0.5, .{ .x = -1, .y = 0 }, cast(testBox(0, 0, 0.5, 0.5, 0), .{ .x = 4, .y = 0 }, testCircle(3, 0, 0.5)));
}

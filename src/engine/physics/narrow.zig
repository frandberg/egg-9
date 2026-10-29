//! Narrow phase: whether two placed shapes overlap, and if so along which direction, how far, and where.

const std = @import("std");
const math = @import("math");
const utils = @import("utils");
const shapes = @import("shapes.zig");

const Vec2f = math.Vec2f;
const Placed = shapes.Placed;
const sub = math.Vector.sub;
const dot = math.Vector.dot;
const scale = math.Vector.mulScalar;
const add = math.Vector.add;

/// How two shapes overlap.
///
/// `normal` is a unit vector pointing **from the first shape toward the second**, and `depth` is how
/// far the second must move along it (or the first against it) to separate them: push apart by
/// `depth` along `normal`. `points` are where they meet — one for a circle, up to two for two boxes,
/// a face against a face — each with its own depth: what turns them, where a push lands off a body's
/// centre.
pub const Manifold = struct {
    normal: Vec2f,
    depth: f32,
    /// At least one.
    points: utils.BoundedArray(Point, 2) = .{},

    /// Where two shapes meet: midway between their surfaces along the normal, in the world, and how far
    /// they overlap there — negative for a gap, as the manifold's `depth` is.
    pub const Point = struct {
        position: Vec2f,
        depth: f32,
    };
};

/// Overlap of `a` and `b`, or `null` if they are apart. **Shapes that only touch do not overlap**: a
/// contact needs positive depth, so two boxes resting edge to edge report nothing, and nothing
/// flickers with float noise at exactly zero.
pub fn collide(a: Placed, b: Placed) ?Manifold {
    return measureSeparation(a, b, 0);
}

/// Like `collide`, but also reports pairs that are *apart by less than `margin`*, with a negative
/// `depth`: the gap. What the solver's speculative contacts are built from — a pair that will close
/// within the step is constrained this step, so a push reaches a crate that was only touching.
///
/// The normal of a separated pair is the direction the gap is measured along: exact for circles and
/// for a circle against a box face; for two boxes, the separating axis with the largest gap, which
/// can underestimate a corner-to-corner distance. That direction is conservative — the solver lets
/// the pair close by at most the reported gap — so it never allows an overlap, only a slightly early
/// stop, which is the standard speculative trade-off. A `margin` of 0 is `collide`.
pub fn measureSeparation(a: Placed, b: Placed, margin: f32) ?Manifold {
    return measureSeparationCulled(a, b, margin, 0, 0);
}

/// A box's faces, as bits: `+x`, `-x`, `+y`, `-y` in its own frame. A set bit marks an *internal*
/// face — one flush against a neighbouring static box — which a contact normal must not come from.
pub const Faces = u4;

/// `measureSeparation`, never reporting a contact through an internal face of either box, so a crate
/// sliding over the seam between two tiles is not stopped by the next tile's side. See `Faces` and
/// `Simulation`'s internal-face pass.
///
/// If every candidate face is internal — a body buried inside a solid block of tiles — the unculled
/// answer stands, so something always pushes it out.
pub fn measureSeparationCulled(a: Placed, b: Placed, margin: f32, internal_a: Faces, internal_b: Faces) ?Manifold {
    return switch (a) {
        .circle => |ca| switch (b) {
            .circle => |cb| circleCircle(ca.center, ca.radius, cb.center, cb.radius, margin),
            .box => circleBox(ca.center, ca.radius, b, margin, internal_b),
        },
        .box => switch (b) {
            .circle => |cb| flip(circleBox(cb.center, cb.radius, a, margin, internal_a)),
            .box => boxBox(a, b, margin, internal_a, internal_b),
        },
    };
}

/// The face of `box` whose outward normal is `normal`, or `null` if `normal` is not one of its face
/// normals (a rotated pair, or a corner direction).
fn faceAlong(box_shape: Placed, normal: Vec2f) ?u2 {
    const box = box_shape.box;
    for (box.axes, 0..) |axis, index| {
        const along = dot(normal, axis);
        if (@abs(along) > 0.9999) return @intCast(index * 2 + @intFromBool(along < 0));
    }
    return null;
}

fn isInternal(box_shape: Placed, faces: Faces, normal: Vec2f) bool {
    if (faces == 0) return false;
    const face = faceAlong(box_shape, normal) orelse return false;
    return faces & (@as(Faces, 1) << face) != 0;
}

/// The same contact seen from the other shape: the normal reversed, the points where they were.
fn flip(manifold: ?Manifold) ?Manifold {
    var m = manifold orelse return null;
    m.normal = scale(m.normal, -1);
    return m;
}

/// A manifold of one point, for a circle of `radius` at `center` meeting another shape along `normal`
/// (from the circle) by `depth`: its surface is at `center + normal·radius`, the other's `depth` back
/// along the normal, and the point is midway.
fn atCircle(center: Vec2f, radius: f32, normal: Vec2f, depth: f32) Manifold {
    var m: Manifold = .{ .normal = normal, .depth = depth };
    m.points.append(.{ .position = add(center, scale(normal, radius - depth / 2)), .depth = depth }) catch unreachable;
    return m;
}

fn circleCircle(center_a: Vec2f, radius_a: f32, center_b: Vec2f, radius_b: f32, margin: f32) ?Manifold {
    const d = sub(center_b, center_a);
    const distance_squared = dot(d, d);
    const reach = radius_a + radius_b;
    if (distance_squared >= (reach + margin) * (reach + margin)) return null;
    const distance = @sqrt(distance_squared);
    // Coincident centres have no direction between them. Any unit vector is a correct answer; a fixed
    // one keeps the result deterministic.
    const normal = if (distance > 0) scale(d, 1 / distance) else Vec2f{ .x = 1, .y = 0 };
    return atCircle(center_a, radius_a, normal, reach - distance);
}

/// Circle first, box second; `measureSeparationCulled` flips the result for the other order.
fn circleBox(center: Vec2f, radius: f32, box_shape: Placed, margin: f32, internal: Faces) ?Manifold {
    const box = box_shape.box;
    // Into the box's frame, where it is axis-aligned.
    const local = box.toLocal(sub(center, box.center));
    const half = box.half_extents;

    const inside = @abs(local.x) <= half.x and @abs(local.y) <= half.y;
    if (inside) {
        // The centre is in the box, so the closest point is on the nearest face, and the circle leaves
        // through that face. The normal points from the circle into the box: *against* the face's
        // outward direction.
        var to_face_x = half.x - @abs(local.x);
        var to_face_y = half.y - @abs(local.y);
        // Never out through an internal face — unless both candidates are, when the nearest stands.
        const x_face: u2 = if (local.x >= 0) 0 else 1;
        const y_face: u2 = if (local.y >= 0) 2 else 3;
        const x_internal = internal & (@as(Faces, 1) << x_face) != 0;
        const y_internal = internal & (@as(Faces, 1) << y_face) != 0;
        if (x_internal and !y_internal) to_face_x = std.math.inf(f32);
        if (y_internal and !x_internal) to_face_y = std.math.inf(f32);
        if (to_face_x <= to_face_y) {
            const outward = if (local.x >= 0) box.axes[0] else scale(box.axes[0], -1);
            return atCircle(center, radius, scale(outward, -1), to_face_x + radius);
        }
        const outward = if (local.y >= 0) box.axes[1] else scale(box.axes[1], -1);
        return atCircle(center, radius, scale(outward, -1), to_face_y + radius);
    }

    const closest = Vec2f{
        .x = std.math.clamp(local.x, -half.x, half.x),
        .y = std.math.clamp(local.y, -half.y, half.y),
    };
    const offset_local = sub(local, closest);
    const distance_squared = dot(offset_local, offset_local);
    if (distance_squared >= (radius + margin) * (radius + margin)) return null;
    const distance = @sqrt(distance_squared);
    // From the circle toward the box: the reverse of the closest point's offset, back in world space.
    const away = box.toWorld(offset_local);
    return atCircle(center, radius, scale(away, -1 / distance), radius - distance);
}

/// Separating axis test over the four face normals. Two convex polygons are apart exactly when one of
/// their face normals separates them, so for two rectangles four axes are the whole test — not an
/// approximation. The axis of least overlap is the contact normal, and its face the reference face the
/// other box's points are found against (`clipPoints`).
fn boxBox(a_shape: Placed, b_shape: Placed, margin: f32, internal_a: Faces, internal_b: Faces) ?Manifold {
    const a = a_shape.box;
    const b = b_shape.box;
    const between = sub(b.center, a.center);
    const axes = [4]Vec2f{ a.axes[0], a.axes[1], b.axes[0], b.axes[1] };

    // The chosen normal, with whether its axis is `a`'s (the first two) — whose box has the face.
    const Choice = struct { manifold: Manifold, of_a: bool };
    var best: ?Choice = null;
    // The same choice among faces neither box has marked internal; used whenever there is one.
    var best_external: ?Choice = null;
    for (axes, 0..) |axis, index| {
        const reach_a = a.reachAlong(axis);
        const reach_b = b.reachAlong(axis);
        const along = dot(between, axis);
        const overlap = reach_a + reach_b - @abs(along);
        // Apart along this axis by more than the margin: no contact. Apart by less, and this is a
        // speculative contact whose gap is the largest separation over the axes — which is the
        // smallest (most negative) overlap, so the same minimum below picks it.
        if (overlap <= -margin) return null;
        // Strictly smaller, so a tie keeps the earlier axis and the result does not depend on float
        // noise between equal overlaps.
        const candidate: Choice = .{ .manifold = .{ .normal = if (along >= 0) axis else scale(axis, -1), .depth = overlap }, .of_a = index < 2 };
        if (best == null or overlap < best.?.manifold.depth) best = candidate;
        // The contact face on `a` faces along the normal; on `b`, against it.
        const normal = candidate.manifold.normal;
        const internal = isInternal(a_shape, internal_a, normal) or isInternal(b_shape, internal_b, scale(normal, -1));
        if (!internal and (best_external == null or overlap < best_external.?.manifold.depth)) best_external = candidate;
    }
    const chosen = best_external orelse best.?;
    var m = chosen.manifold;
    // The reference face is the chosen axis's box's, facing the other; the other box's face is clipped
    // against it.
    m.points = if (chosen.of_a)
        clipPoints(a, b, m.normal, m.depth, margin)
    else
        clipPoints(b, a, scale(m.normal, -1), m.depth, margin);
    return m;
}

/// `v`'s component along axis `index`: its x for 0, its y for 1.
fn component(v: Vec2f, index: usize) f32 {
    return if (index == 0) v.x else v.y;
}

/// Where `incident` meets `reference`'s face whose outward normal is `normal`: the face of `incident`
/// most against that normal, cut to the reference face's width, each end kept while it is within
/// `margin` of the face — at least the deepest, so a contact always has a point. Each point is midway
/// between the incident end and the reference face; its depth is how far that end is past the face.
fn clipPoints(reference: shapes.Placed.Box, incident: shapes.Placed.Box, normal: Vec2f, depth: f32, margin: f32) utils.BoundedArray(Manifold.Point, 2) {
    // The reference face: its centre, its direction along it, and its half-width.
    const ref_axis: usize = if (@abs(dot(normal, reference.axes[0])) >= @abs(dot(normal, reference.axes[1]))) 0 else 1;
    const face_center = add(reference.center, scale(normal, component(reference.half_extents, ref_axis)));
    const tangent = reference.axes[1 - ref_axis];
    const half_width = component(reference.half_extents, 1 - ref_axis);

    // The incident face: the one whose outward normal is most against `normal`.
    var inc_axis: usize = 0;
    var inc_sign: f32 = 1;
    var most_against: f32 = std.math.inf(f32);
    for (incident.axes, 0..) |axis, index| {
        for ([_]f32{ 1, -1 }) |sign| {
            const facing = dot(scale(axis, sign), normal);
            if (facing < most_against) {
                most_against = facing;
                inc_axis = index;
                inc_sign = sign;
            }
        }
    }
    const inc_center = add(incident.center, scale(incident.axes[inc_axis], inc_sign * component(incident.half_extents, inc_axis)));
    const inc_along = scale(incident.axes[1 - inc_axis], component(incident.half_extents, 1 - inc_axis));
    var ends = [2]Vec2f{ sub(inc_center, inc_along), add(inc_center, inc_along) };

    // Cut the incident face to the reference face's two sides, where it reaches past them.
    for ([_]f32{ 1, -1 }) |side| {
        const limit = half_width;
        const reach = [2]f32{ side * dot(sub(ends[0], face_center), tangent), side * dot(sub(ends[1], face_center), tangent) };
        if (reach[0] > limit and reach[1] > limit) continue;
        if (reach[0] > limit) ends[0] = add(ends[0], scale(sub(ends[1], ends[0]), (reach[0] - limit) / (reach[0] - reach[1])));
        if (reach[1] > limit) ends[1] = add(ends[1], scale(sub(ends[0], ends[1]), (reach[1] - limit) / (reach[1] - reach[0])));
    }

    var points: utils.BoundedArray(Manifold.Point, 2) = .{};
    var deepest: Manifold.Point = undefined;
    var deepest_depth = -std.math.inf(f32);
    for (ends) |end| {
        const end_depth = -dot(sub(end, face_center), normal);
        const point: Manifold.Point = .{ .position = add(end, scale(normal, end_depth / 2)), .depth = end_depth };
        if (end_depth > deepest_depth) {
            deepest_depth = end_depth;
            deepest = point;
        }
        if (end_depth > -margin) points.append(point) catch unreachable;
    }
    // A pair the axes call touching has at least its deepest end; a margin of 0 with an end exactly on
    // the face would otherwise leave it with none.
    if (points.len == 0) {
        deepest.depth = depth;
        points.append(deepest) catch unreachable;
    }
    return points;
}

const fixtures = @import("fixtures.zig");
const testCircle = fixtures.placedCircle;
const testBox = fixtures.placedBox;

fn expectManifold(expected_normal: Vec2f, expected_depth: f32, actual: ?Manifold) !void {
    const m = actual orelse return error.TestExpectedContact;
    try std.testing.expectApproxEqAbs(expected_normal.x, m.normal.x, 1e-5);
    try std.testing.expectApproxEqAbs(expected_normal.y, m.normal.y, 1e-5);
    try std.testing.expectApproxEqAbs(expected_depth, m.depth, 1e-5);
}

test "overlapping circles push apart along the line between their centres" {
    // 3-4-5 triangle: centres 5 apart, radii summing to 6.
    try expectManifold(.{ .x = 0.6, .y = 0.8 }, 1, collide(testCircle(0, 0, 2), testCircle(3, 4, 4)));
    // The other order reverses the normal and keeps the depth.
    try expectManifold(.{ .x = -0.6, .y = -0.8 }, 1, collide(testCircle(3, 4, 4), testCircle(0, 0, 2)));
}

test "circles that are apart or only touching report nothing" {
    try std.testing.expectEqual(@as(?Manifold, null), collide(testCircle(0, 0, 1), testCircle(3, 0, 1)));
    try std.testing.expectEqual(@as(?Manifold, null), collide(testCircle(0, 0, 1), testCircle(2, 0, 1)));
}

test "a circle beside a box is pushed out of the nearest face" {
    // Box spans x in [-1, 1]; a radius-1 circle at x = -1.5 reaches 0.5 into it.
    try expectManifold(.{ .x = 1, .y = 0 }, 0.5, collide(testCircle(-1.5, 0, 1), testBox(0, 0, 2, 2, 0)));
    try expectManifold(.{ .x = -1, .y = 0 }, 0.5, collide(testBox(0, 0, 2, 2, 0), testCircle(-1.5, 0, 1)));
}

test "a circle near a box corner is measured to the corner, not the face planes" {
    // Diagonally off the corner (1, 1) by 0.6 on each axis: 0.849 away, so a radius-0.8 circle misses
    // even though it overlaps both face planes — the case a plane-only test gets wrong.
    try std.testing.expectEqual(@as(?Manifold, null), collide(testCircle(1.6, 1.6, 0.8), testBox(0, 0, 2, 2, 0)));
    const reach = 0.9 - 0.6 * std.math.sqrt2;
    try expectManifold(.{ .x = -std.math.sqrt1_2, .y = -std.math.sqrt1_2 }, reach, collide(testCircle(1.6, 1.6, 0.9), testBox(0, 0, 2, 2, 0)));
}

test "a circle whose centre is inside a box leaves through the nearest face" {
    // Centre 0.2 from the right face: the circle must travel 0.2 + its radius to clear it, and the
    // normal points from the circle into the box, away from that face.
    try expectManifold(.{ .x = -1, .y = 0 }, 0.7, collide(testCircle(0.8, 0, 0.5), testBox(0, 0, 2, 2, 0)));
}

test "a rotated box is tested in its own frame" {
    // A thin box turned upright: unrotated it would reach x = 2 and swallow the circle at x = 1.5.
    try std.testing.expectEqual(@as(?Manifold, null), collide(testCircle(1.5, 0, 0.25), testBox(0, 0, 4, 1, std.math.pi / 2.0)));
    try std.testing.expect(collide(testCircle(0, 1.5, 0.25), testBox(0, 0, 4, 1, std.math.pi / 2.0)) != null);
}

test "axis-aligned boxes separate along the axis of least overlap" {
    // Overlap 0.5 in x and 1.5 in y: x is the cheaper way out.
    try expectManifold(.{ .x = 1, .y = 0 }, 0.5, collide(testBox(0, 0, 2, 2, 0), testBox(1.5, 0.5, 2, 2, 0)));
    try expectManifold(.{ .x = -1, .y = 0 }, 0.5, collide(testBox(1.5, 0.5, 2, 2, 0), testBox(0, 0, 2, 2, 0)));
}

test "boxes that are apart or touching edge to edge report nothing" {
    try std.testing.expectEqual(@as(?Manifold, null), collide(testBox(0, 0, 2, 2, 0), testBox(2, 0, 2, 2, 0)));
    try std.testing.expectEqual(@as(?Manifold, null), collide(testBox(0, 0, 2, 2, 0), testBox(3, 0, 2, 2, 0)));
}

test "a diamond off a square's corner is separated by the diamond's own face" {
    // The diamond's bounds overlap the square's, and so do their projections on the square's axes —
    // only the diamond's 45° face normal separates them. A test using one box's axes misses this.
    const square = testBox(0, 0, 2, 2, 0);
    const diamond = testBox(2.3, 2.3, 2, 2, std.math.pi / 4.0);
    try std.testing.expect(square.bounds().overlaps(diamond.bounds()));
    try std.testing.expectEqual(@as(?Manifold, null), collide(square, diamond));
    try std.testing.expectEqual(@as(?Manifold, null), collide(diamond, square));
    // Moved closer, the diamond's tip enters the corner and the 45° axis is the way out.
    const touching = testBox(1.6, 1.6, 2, 2, std.math.pi / 4.0);
    const m = collide(square, touching) orelse return error.TestExpectedContact;
    try std.testing.expectApproxEqAbs(std.math.sqrt1_2, m.normal.x, 1e-5);
    try std.testing.expectApproxEqAbs(std.math.sqrt1_2, m.normal.y, 1e-5);
}

test "separation reports a gap under the margin, with a negative depth, and nothing beyond it" {
    // Circles 0.5 apart edge to edge.
    try expectManifold(.{ .x = 1, .y = 0 }, -0.5, measureSeparation(testCircle(0, 0, 1), testCircle(2.5, 0, 1), 1));
    try std.testing.expectEqual(@as(?Manifold, null), measureSeparation(testCircle(0, 0, 1), testCircle(2.5, 0, 1), 0.4));
    // Touching exactly: depth 0 with any margin, still nothing from `collide`.
    try expectManifold(.{ .x = 1, .y = 0 }, 0, measureSeparation(testCircle(0, 0, 1), testCircle(2, 0, 1), 0.1));
    try std.testing.expectEqual(@as(?Manifold, null), collide(testCircle(0, 0, 1), testCircle(2, 0, 1)));
}

test "a circle's gap to a box is measured to the face, or to the corner" {
    // Above the top face (at y = 1) by 0.25: normal straight down into the box.
    try expectManifold(.{ .x = 0, .y = -1 }, -0.25, measureSeparation(testCircle(0, 1.75, 0.5), testBox(0, 0, 2, 2, 0), 1));
    // Off the corner (1, 1) diagonally: the closest point is the corner, at distance sqrt(2)·0.5.
    const d = std.math.sqrt1_2;
    // Gap: 0.5·sqrt(2) − 0.5 = 0.2071.
    try expectManifold(.{ .x = -d, .y = -d }, 0.5 - 0.5 * std.math.sqrt2, measureSeparation(testCircle(1.5, 1.5, 0.5), testBox(0, 0, 2, 2, 0), 1));
}

test "two separated boxes report the gap along the separating face" {
    // A to the left, B to the right, faces 0.3 apart.
    try expectManifold(.{ .x = 1, .y = 0 }, -0.3, measureSeparation(testBox(0, 0, 2, 2, 0), testBox(2.3, 0.2, 2, 2, 0), 0.5));
    try std.testing.expectEqual(@as(?Manifold, null), measureSeparation(testBox(0, 0, 2, 2, 0), testBox(2.3, 0.2, 2, 2, 0), 0.2));
}

test "a contact never comes through an internal face" {
    // A crate exactly at the seam between two tiles: to the right-hand tile it touches a side face
    // and a top face at once, and the side face wins the tie — a ghost wall.
    const crate = testBox(0, 0.5, 1, 1, 0);
    const right_tile = testBox(1, -0.5, 1, 1, 0);
    try expectManifold(.{ .x = 1, .y = 0 }, 0, measureSeparation(crate, right_tile, 0.1));
    // With the tile's left face (-x, bit 1) marked internal, only the top face remains.
    try expectManifold(.{ .x = 0, .y = -1 }, 0, measureSeparationCulled(crate, right_tile, 0.1, 0, 0b0010));
    // A circle inside a box nearest an internal face leaves through the other.
    const inside = testCircle(0.45, 0.2, 0.1);
    try expectManifold(.{ .x = -1, .y = 0 }, 0.15, measureSeparation(inside, testBox(0, 0, 1, 1, 0), 0));
    try expectManifold(.{ .x = 0, .y = -1 }, 0.4, measureSeparationCulled(inside, testBox(0, 0, 1, 1, 0), 0, 0, 0b0001));
}

/// That `actual` meets at exactly `expected`, in order, each point at its position and depth.
fn expectPoints(expected: []const Manifold.Point, actual: ?Manifold) !void {
    const m = actual orelse return error.TestExpectedContact;
    const points = m.points.constSlice();
    try std.testing.expectEqual(expected.len, points.len);
    for (expected, points) |want, got| {
        try std.testing.expectApproxEqAbs(want.position.x, got.position.x, 1e-5);
        try std.testing.expectApproxEqAbs(want.position.y, got.position.y, 1e-5);
        try std.testing.expectApproxEqAbs(want.depth, got.depth, 1e-5);
    }
}

test "a box resting flat on a box meets it at both ends of its bottom face" {
    // A 1x1 box over x in [0, 1], its bottom at y = 0.9: 0.1 into the top of a 2x2 box (top at y = 1).
    // Its bottom face's ends, each 0.1 deep, are the points, midway between the faces at y = 0.95.
    const resting = testBox(0.5, 1.4, 1, 1, 0);
    try expectPoints(&.{
        .{ .position = .{ .x = 0, .y = 0.95 }, .depth = 0.1 },
        .{ .position = .{ .x = 1, .y = 0.95 }, .depth = 0.1 },
    }, collide(testBox(0, 0, 2, 2, 0), resting));
}

test "a face wider than the face it meets is cut to that face's width" {
    // A 1x1 box over x in [-0.5, 0.5] sitting 0.1 into a 4x2 floor: the floor's top face runs from
    // x = -2 to 2, and only the part under the small box is in contact.
    try expectPoints(&.{
        .{ .position = .{ .x = -0.5, .y = 0.95 }, .depth = 0.1 },
        .{ .position = .{ .x = 0.5, .y = 0.95 }, .depth = 0.1 },
    }, collide(testBox(0, 1.4, 1, 1, 0), testBox(0, 0, 4, 2, 0)));
}

test "a box standing on its corner meets the face at that corner alone" {
    // A 2x2 box turned 45°, its lowest corner 0.1 into the top of a 2x2 box: one point, at the corner's
    // x, midway between the corner (y = 0.9) and the face (y = 1). Its other end is far above the face.
    const diamond = testBox(0, 1 + std.math.sqrt2 - 0.1, 2, 2, std.math.pi / 4.0);
    try expectPoints(&.{.{ .position = .{ .x = 0, .y = 0.95 }, .depth = 0.1 }}, collide(testBox(0, 0, 2, 2, 0), diamond));
}

test "a circle meets a shape at one point, midway between their surfaces, from either side" {
    // A radius-0.5 circle 0.1 into the top of a 2x2 box: its lowest point is at y = 0.9, the face at 1.
    const point: Manifold.Point = .{ .position = .{ .x = 0, .y = 0.95 }, .depth = 0.1 };
    try expectPoints(&.{point}, collide(testCircle(0, 1.4, 0.5), testBox(0, 0, 2, 2, 0)));
    try expectPoints(&.{point}, collide(testBox(0, 0, 2, 2, 0), testCircle(0, 1.4, 0.5)));
    // Off the corner (1, 1): midway between the corner, 0.6·sqrt(2) from the centre along the normal,
    // and the circle's surface, 0.9 from it.
    const d = std.math.sqrt1_2;
    const along: f32 = (0.9 + 0.6 * std.math.sqrt2) / 2.0;
    try expectPoints(&.{.{ .position = .{ .x = 1.6 - d * along, .y = 1.6 - d * along }, .depth = 0.9 - 0.6 * std.math.sqrt2 }}, collide(testCircle(1.6, 1.6, 0.9), testBox(0, 0, 2, 2, 0)));
    // Two circles: 3-4-5, 1 deep; midway between a's surface (2 along) and b's (1 along).
    try expectPoints(&.{.{ .position = .{ .x = 0.6 * 1.5, .y = 0.8 * 1.5 }, .depth = 1 }}, collide(testCircle(0, 0, 2), testCircle(3, 4, 4)));
}

test "boxes apart by less than the margin meet at points with the gap as a negative depth" {
    // Faces 0.3 apart, the right box 0.2 higher: its left face spans y in [-0.8, 1.2], cut to the left
    // box's right face, y in [-1, 1], at x midway, 1.15.
    try expectPoints(&.{
        .{ .position = .{ .x = 1.15, .y = -0.8 }, .depth = -0.3 },
        .{ .position = .{ .x = 1.15, .y = 1 }, .depth = -0.3 },
    }, measureSeparation(testBox(0, 0, 2, 2, 0), testBox(2.3, 0.2, 2, 2, 0), 0.5));
}

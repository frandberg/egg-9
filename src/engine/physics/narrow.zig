//! Narrow phase: whether two placed shapes overlap, and if so along which direction and how far.

const std = @import("std");
const math = @import("math");
const shapes = @import("shapes.zig");

const Vec2f = math.Vec2f;
const Placed = shapes.Placed;
const sub = math.Vector.sub;
const dot = math.Vector.dot;
const scale = math.Vector.mulScalar;

/// How two shapes overlap.
///
/// `normal` is a unit vector pointing **from the first shape toward the second**, and `depth` is how
/// far the second must move along it (or the first against it) to separate them. That is what a
/// response needs — push apart by `depth` along `normal` — so detection computes it now, though
/// nothing in the engine resolves contacts yet.
pub const Manifold = struct {
    normal: Vec2f,
    depth: f32,
};

/// Overlap of `a` and `b`, or `null` if they are apart. **Shapes that only touch do not overlap**: a
/// contact needs positive depth, so two boxes resting edge to edge report nothing — what a resting
/// stack wants, and the only answer that does not flicker with float noise at exactly zero.
pub fn collide(a: Placed, b: Placed) ?Manifold {
    return switch (a) {
        .circle => |ca| switch (b) {
            .circle => |cb| circleCircle(ca.center, ca.radius, cb.center, cb.radius),
            .box => circleBox(ca.center, ca.radius, b),
        },
        .box => switch (b) {
            .circle => |cb| flip(circleBox(cb.center, cb.radius, a)),
            .box => boxBox(a, b),
        },
    };
}

fn flip(manifold: ?Manifold) ?Manifold {
    const m = manifold orelse return null;
    return .{ .normal = scale(m.normal, -1), .depth = m.depth };
}

fn circleCircle(center_a: Vec2f, radius_a: f32, center_b: Vec2f, radius_b: f32) ?Manifold {
    const d = sub(center_b, center_a);
    const distance_squared = dot(d, d);
    const reach = radius_a + radius_b;
    if (distance_squared >= reach * reach) return null;
    const distance = @sqrt(distance_squared);
    // Coincident centres have no direction between them. Any unit vector is a correct answer; a fixed
    // one keeps the result deterministic.
    const normal = if (distance > 0) scale(d, 1 / distance) else Vec2f{ .x = 1, .y = 0 };
    return .{ .normal = normal, .depth = reach - distance };
}

/// Circle first, box second; `collide` flips the result for the other order.
fn circleBox(center: Vec2f, radius: f32, box_shape: Placed) ?Manifold {
    const box = box_shape.box;
    // Into the box's frame, where it is axis-aligned.
    const d = sub(center, box.center);
    const local = Vec2f{ .x = dot(d, box.axes[0]), .y = dot(d, box.axes[1]) };
    const half = box.half_extents;

    const inside = @abs(local.x) <= half.x and @abs(local.y) <= half.y;
    if (inside) {
        // The centre is in the box, so the closest point is on the nearest face, and the circle leaves
        // through that face. The normal points from the circle into the box: *against* the face's
        // outward direction.
        const to_face_x = half.x - @abs(local.x);
        const to_face_y = half.y - @abs(local.y);
        if (to_face_x <= to_face_y) {
            const outward = if (local.x >= 0) box.axes[0] else scale(box.axes[0], -1);
            return .{ .normal = scale(outward, -1), .depth = to_face_x + radius };
        }
        const outward = if (local.y >= 0) box.axes[1] else scale(box.axes[1], -1);
        return .{ .normal = scale(outward, -1), .depth = to_face_y + radius };
    }

    const closest = Vec2f{
        .x = std.math.clamp(local.x, -half.x, half.x),
        .y = std.math.clamp(local.y, -half.y, half.y),
    };
    const offset_local = sub(local, closest);
    const distance_squared = dot(offset_local, offset_local);
    if (distance_squared >= radius * radius) return null;
    const distance = @sqrt(distance_squared);
    // From the circle toward the box: the reverse of the closest point's offset, back in world space.
    const away = Vec2f{
        .x = box.axes[0].x * offset_local.x + box.axes[1].x * offset_local.y,
        .y = box.axes[0].y * offset_local.x + box.axes[1].y * offset_local.y,
    };
    return .{ .normal = scale(away, -1 / distance), .depth = radius - distance };
}

/// Separating axis test over the four face normals. Two convex polygons are apart exactly when one of
/// their face normals separates them, so for two rectangles four axes are the whole test — not an
/// approximation. The axis of least overlap is the contact normal.
fn boxBox(a_shape: Placed, b_shape: Placed) ?Manifold {
    const a = a_shape.box;
    const b = b_shape.box;
    const between = sub(b.center, a.center);
    const axes = [4]Vec2f{ a.axes[0], a.axes[1], b.axes[0], b.axes[1] };

    var best: ?Manifold = null;
    for (axes) |axis| {
        const reach_a = a.half_extents.x * @abs(dot(a.axes[0], axis)) + a.half_extents.y * @abs(dot(a.axes[1], axis));
        const reach_b = b.half_extents.x * @abs(dot(b.axes[0], axis)) + b.half_extents.y * @abs(dot(b.axes[1], axis));
        const separation = dot(between, axis);
        const overlap = reach_a + reach_b - @abs(separation);
        if (overlap <= 0) return null;
        // Strictly smaller, so a tie keeps the earlier axis and the result does not depend on float
        // noise between equal overlaps.
        if (best == null or overlap < best.?.depth) {
            best = .{ .normal = if (separation >= 0) axis else scale(axis, -1), .depth = overlap };
        }
    }
    return best;
}

const Collider = shapes.Collider;

fn testCircle(x: f32, y: f32, radius: f32) Placed {
    return Placed.place(.{ .shape = .{ .circle = .{ .radius = radius } } }, .{ .x = x, .y = y }, 0);
}

fn testBox(x: f32, y: f32, half_x: f32, half_y: f32, rotation: f32) Placed {
    return Placed.place(.{ .shape = .{ .box = .{ .half_extents = .{ .x = half_x, .y = half_y } } } }, .{ .x = x, .y = y }, rotation);
}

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
    try expectManifold(.{ .x = 1, .y = 0 }, 0.5, collide(testCircle(-1.5, 0, 1), testBox(0, 0, 1, 1, 0)));
    try expectManifold(.{ .x = -1, .y = 0 }, 0.5, collide(testBox(0, 0, 1, 1, 0), testCircle(-1.5, 0, 1)));
}

test "a circle near a box corner is measured to the corner, not the face planes" {
    // Diagonally off the corner (1, 1) by 0.6 on each axis: 0.849 away, so a radius-0.8 circle misses
    // even though it overlaps both face planes — the case a plane-only test gets wrong.
    try std.testing.expectEqual(@as(?Manifold, null), collide(testCircle(1.6, 1.6, 0.8), testBox(0, 0, 1, 1, 0)));
    const reach = 0.9 - 0.6 * std.math.sqrt2;
    try expectManifold(.{ .x = -std.math.sqrt1_2, .y = -std.math.sqrt1_2 }, reach, collide(testCircle(1.6, 1.6, 0.9), testBox(0, 0, 1, 1, 0)));
}

test "a circle whose centre is inside a box leaves through the nearest face" {
    // Centre 0.2 from the right face: the circle must travel 0.2 + its radius to clear it, and the
    // normal points from the circle into the box, away from that face.
    try expectManifold(.{ .x = -1, .y = 0 }, 0.7, collide(testCircle(0.8, 0, 0.5), testBox(0, 0, 1, 1, 0)));
}

test "a rotated box is tested in its own frame" {
    // A thin box turned upright: unrotated it would reach x = 2 and swallow the circle at x = 1.5.
    try std.testing.expectEqual(@as(?Manifold, null), collide(testCircle(1.5, 0, 0.25), testBox(0, 0, 2, 0.5, std.math.pi / 2.0)));
    try std.testing.expect(collide(testCircle(0, 1.5, 0.25), testBox(0, 0, 2, 0.5, std.math.pi / 2.0)) != null);
}

test "axis-aligned boxes separate along the axis of least overlap" {
    // Overlap 0.5 in x and 1.5 in y: x is the cheaper way out.
    try expectManifold(.{ .x = 1, .y = 0 }, 0.5, collide(testBox(0, 0, 1, 1, 0), testBox(1.5, 0.5, 1, 1, 0)));
    try expectManifold(.{ .x = -1, .y = 0 }, 0.5, collide(testBox(1.5, 0.5, 1, 1, 0), testBox(0, 0, 1, 1, 0)));
}

test "boxes that are apart or touching edge to edge report nothing" {
    try std.testing.expectEqual(@as(?Manifold, null), collide(testBox(0, 0, 1, 1, 0), testBox(2, 0, 1, 1, 0)));
    try std.testing.expectEqual(@as(?Manifold, null), collide(testBox(0, 0, 1, 1, 0), testBox(3, 0, 1, 1, 0)));
}

test "a diamond off a square's corner is separated by the diamond's own face" {
    // The diamond's bounds overlap the square's, and so do their projections on the square's axes —
    // only the diamond's 45° face normal separates them. A test using one box's axes misses this.
    const square = testBox(0, 0, 1, 1, 0);
    const diamond = testBox(2.3, 2.3, 1, 1, std.math.pi / 4.0);
    try std.testing.expect(square.bounds().overlaps(diamond.bounds()));
    try std.testing.expectEqual(@as(?Manifold, null), collide(square, diamond));
    try std.testing.expectEqual(@as(?Manifold, null), collide(diamond, square));
    // Moved closer, the diamond's tip enters the corner and the 45° axis is the way out.
    const touching = testBox(1.6, 1.6, 1, 1, std.math.pi / 4.0);
    const m = collide(square, touching) orelse return error.TestExpectedContact;
    try std.testing.expectApproxEqAbs(std.math.sqrt1_2, m.normal.x, 1e-5);
    try std.testing.expectApproxEqAbs(std.math.sqrt1_2, m.normal.y, 1e-5);
}

//! How far a point or a convex shape moves along a straight line before it meets another shape — pure
//! geometry, which the simulation's casts run against each body near the line. A ray is met exactly by
//! each shape; a shape is advanced conservatively: by GJK, the distance left, divided by how fast the
//! motion closes it, until nothing is left — never past the hit, and exact to a tenth of a millimeter,
//! for any pair of convex shapes, a mesh's triangles among them.
//!
//! **Starting inside is a hit at 0**, the normal the way out; starting touching is a hit at 0 only when
//! moving into what it touches. Exact for motion without turning.

const std = @import("std");
const math = @import("math");
const shapes = @import("shapes.zig");
const gjk = @import("narrow/gjk.zig");
const closest = @import("narrow/closest.zig");
const manifold = @import("narrow/manifold.zig");
const triangle_file = @import("narrow/triangle.zig");
const tree = @import("mesh/tree.zig");
const mesh_contacts = @import("mesh/contacts.zig");

const Placed = shapes.Placed;
const Vec3f = math.Vec3f;
const Vector = math.Vector;

const add = Vector.add;
const sub = Vector.sub;
const dot = Vector.dot;
const scale = Vector.mulScalar;

pub const Cast = struct {
    /// How much of the motion is made before meeting: 0 to 1.
    fraction: f32,
    /// Out of the shape met, toward what was cast, unit length.
    normal: Vec3f,
};

/// Where a point moving from `origin` by `motion` first meets `shape`, or `null` if it does not.
pub fn castPoint(origin: Vec3f, motion: Vec3f, shape: Placed) ?Cast {
    return switch (shape) {
        .sphere => |sphere| raySphere(origin, motion, sphere.center, sphere.radius),
        .capsule => |capsule| rayCapsule(origin, motion, capsule),
        .box => |box| rayBox(origin, motion, box),
        .mesh => |mesh| rayMesh(origin, motion, mesh),
    };
}

fn raySphere(origin: Vec3f, motion: Vec3f, center: Vec3f, radius: f32) ?Cast {
    const from = sub(origin, center);
    const c = dot(from, from) - radius * radius;
    if (c <= 0) return .{ .fraction = 0, .normal = outOf(from, motion) };
    const a = dot(motion, motion);
    if (a == 0) return null;
    const b = dot(from, motion);
    const discriminant = b * b - a * c;
    if (b >= 0 or discriminant < 0) return null;
    const t = (-b - @sqrt(discriminant)) / a;
    if (t > 1) return null;
    return .{ .fraction = t, .normal = Vector.normalize(add(from, scale(motion, t))) };
}

/// `from`'s direction, or, of no length, back along the motion.
fn outOf(from: Vec3f, motion: Vec3f) Vec3f {
    if (Vector.length(from) > 1e-9) return Vector.normalize(from);
    if (Vector.length(motion) > 1e-9) return Vector.normalize(scale(motion, -1));
    return .{ .x = 0, .y = 1, .z = 0 };
}

fn rayCapsule(origin: Vec3f, motion: Vec3f, capsule: Placed.Capsule) ?Cast {
    const nearest = closest.closestOnSegment(origin, capsule.a, capsule.b);
    if (Vector.length(sub(origin, nearest.point)) <= capsule.radius) return .{ .fraction = 0, .normal = outOf(sub(origin, nearest.point), motion) };
    // The nearer of the two end spheres and the cylinder between them.
    var best: ?Cast = null;
    for ([2]Vec3f{ capsule.a, capsule.b }) |end| {
        if (raySphere(origin, motion, end, capsule.radius)) |hit| if (best == null or hit.fraction < best.?.fraction) {
            best = hit;
        };
    }
    const axis = sub(capsule.b, capsule.a);
    const length_squared = dot(axis, axis);
    if (length_squared > 0) {
        // Square to the axis, the cylinder is a circle.
        const from = sub(origin, capsule.a);
        const flat_from = sub(from, scale(axis, dot(from, axis) / length_squared));
        const flat_motion = sub(motion, scale(axis, dot(motion, axis) / length_squared));
        const a = dot(flat_motion, flat_motion);
        const b = dot(flat_from, flat_motion);
        const c = dot(flat_from, flat_from) - capsule.radius * capsule.radius;
        const discriminant = b * b - a * c;
        if (a > 0 and b < 0 and discriminant >= 0) {
            const t = (-b - @sqrt(discriminant)) / a;
            const along = dot(add(from, scale(motion, t)), axis) / length_squared;
            if (t <= 1 and along >= 0 and along <= 1 and (best == null or t < best.?.fraction)) {
                best = .{ .fraction = t, .normal = Vector.normalize(add(flat_from, scale(flat_motion, t))) };
            }
        }
    }
    return best;
}

fn rayBox(origin: Vec3f, motion: Vec3f, box: Placed.Box) ?Cast {
    // In the box's frame, against its slabs.
    const from = sub(origin, box.center);
    const halves = [3]f32{ box.half_extents.x, box.half_extents.y, box.half_extents.z };
    var near: f32 = 0;
    var far: f32 = 1;
    var entered: ?struct { axis: usize, sign: f32 } = null;
    var inside = true;
    for (0..3) |axis| {
        const o = dot(from, box.axes[axis]);
        const d = dot(motion, box.axes[axis]);
        if (@abs(o) > halves[axis]) inside = false;
        if (d == 0) {
            if (@abs(o) > halves[axis]) return null;
            continue;
        }
        const t0 = (-halves[axis] - o) / d;
        const t1 = (halves[axis] - o) / d;
        const enter = @min(t0, t1);
        if (enter > near) {
            near = enter;
            entered = .{ .axis = axis, .sign = if (d > 0) -1 else 1 };
        }
        far = @min(far, @max(t0, t1));
        if (near > far) return null;
    }
    if (inside) {
        // The way out is the face nearest the start.
        var axis: usize = 0;
        var room = std.math.inf(f32);
        var sign: f32 = 1;
        for (0..3) |candidate| {
            const o = dot(from, box.axes[candidate]);
            if (halves[candidate] - @abs(o) < room) {
                room = halves[candidate] - @abs(o);
                axis = candidate;
                sign = if (o < 0) -1 else 1;
            }
        }
        return .{ .fraction = 0, .normal = scale(box.axes[axis], sign) };
    }
    const face = entered orelse return null;
    return .{ .fraction = near, .normal = scale(box.axes[face.axis], face.sign) };
}

fn rayMesh(origin: Vec3f, motion: Vec3f, mesh: Placed.Mesh) ?Cast {
    // Carried into the mesh's frame, direction and all, a hit there is at the same fraction.
    const local: math.Ray3f = .{
        .origin = math.Matrix.mulVecAffine(mesh.inverse, origin),
        .direction = carryDirection(mesh.inverse, motion),
    };
    const hit = tree.castRay(mesh.mesh.parts, local, 1) orelse return null;
    const triangle = mesh_contacts.placeTriangle(mesh, hit.triangle);
    const normal = triangle.normal();
    return .{ .fraction = hit.t, .normal = if (dot(normal, motion) > 0) scale(normal, -1) else normal };
}

fn carryDirection(matrix: math.Mat4f, direction: Vec3f) Vec3f {
    const carried = matrix[0] * @as(@Vector(4, f32), @splat(direction.x)) + matrix[1] * @as(@Vector(4, f32), @splat(direction.y)) + matrix[2] * @as(@Vector(4, f32), @splat(direction.z));
    return .{ .x = carried[0], .y = carried[1], .z = carried[2] };
}

/// A convex shape's core and its radius: a point, a segment or a box.
const Rounded = struct { core: gjk.Core, radius: f32 };

fn roundedOf(shape: Placed) Rounded {
    return switch (shape) {
        .sphere => |sphere| .{ .core = .{ .point = sphere.center }, .radius = sphere.radius },
        .capsule => |capsule| .{ .core = .{ .segment = .{ capsule.a, capsule.b } }, .radius = capsule.radius },
        .box => |box| .{ .core = .{ .box = box }, .radius = 0 },
        .mesh => unreachable,
    };
}

fn moveCore(core: gjk.Core, offset: Vec3f) gjk.Core {
    return switch (core) {
        .point => |point| .{ .point = add(point, offset) },
        .segment => |ends| .{ .segment = .{ add(ends[0], offset), add(ends[1], offset) } },
        .triangle => |corners| .{ .triangle = .{ add(corners[0], offset), add(corners[1], offset), add(corners[2], offset) } },
        .box => |box| .{ .box = .{ .center = add(box.center, offset), .axes = box.axes, .half_extents = box.half_extents } },
    };
}

/// How close a cast comes before it calls it met: a tenth of a millimeter.
const tolerance = 1e-4;

/// Where `mover`, a sphere, a capsule or a box moving by `motion`, first meets `target`, any shape, or
/// `null` if it does not.
pub fn cast(mover: Placed, motion: Vec3f, target: Placed) ?Cast {
    const moving = roundedOf(mover);
    return switch (target) {
        .mesh => |mesh| castMesh(mover, moving, motion, mesh),
        else => blk: {
            const still = roundedOf(target);
            if (castCores(moving, motion, still)) |hit| {
                if (hit.fraction > 0) break :blk hit;
                // Overlapping from the start: the way out is the narrow phase's.
                if (manifold.measureSeparation(mover, target, 0)) |met| break :blk .{ .fraction = 0, .normal = scale(met.normal, -1) };
                break :blk hit;
            }
            break :blk null;
        },
    };
}

fn castCores(moving: Rounded, motion: Vec3f, still: Rounded) ?Cast {
    var t: f32 = 0;
    const reach = moving.radius + still.radius;
    for (0..64) |_| {
        const measured = gjk.measureDistance(moveCore(moving.core, scale(motion, t)), still.core);
        const gap = measured.distance - reach;
        // The way from the mover to the target, which a hit's normal is the reverse of.
        const toward = if (measured.overlap or measured.distance < 1e-9) Vector.normalize(motion) else scale(sub(measured.on_second, measured.on_first), 1 / measured.distance);
        const closing = dot(motion, toward);
        if (measured.overlap or gap <= -tolerance) return .{ .fraction = t, .normal = scale(toward, -1) };
        // Touching, within the tolerance either way: met only when moving toward it, so a shape
        // resting on a floor casts up off it freely.
        if (gap <= tolerance) return if (closing > 0) .{ .fraction = t, .normal = scale(toward, -1) } else null;
        if (closing <= 1e-9) return null;
        t += gap / closing;
        if (t > 1) return null;
    }
    return null;
}

fn castMesh(mover: Placed, moving: Rounded, motion: Vec3f, mesh: Placed.Mesh) ?Cast {
    const start = mover.bounds();
    const swept = start.merge(.{ .min = add(start.min, motion), .max = add(start.max, motion) }).expand(tolerance);
    var best: ?Cast = null;
    var overlaps: tree.Overlaps = .init(mesh.mesh.parts, swept.placed(mesh.inverse));
    while (overlaps.next()) |index| {
        const triangle = mesh_contacts.placeTriangle(mesh, index);
        const hit = castCores(moving, motion, .{ .core = .{ .triangle = triangle.corners }, .radius = 0 }) orelse continue;
        var found = hit;
        if (found.fraction == 0) {
            // Overlapping from the start: out the way the triangle pushes.
            if (triangle_file.collideTriangle(mover, triangle, 0)) |met| found.normal = scale(met.normal, -1);
        }
        if (best == null or found.fraction < best.?.fraction) best = found;
    }
    return best;
}

const testing = std.testing;

test "a ray meets a sphere, a capsule's side and end, and a box's face where it enters, with their normals" {
    const sphere = Placed.place(.{ .shape = .{ .sphere = .{ .radius = 1 } } }, .{ .x = 0, .y = 0, .z = 5 }, .identity, null);
    const hit = castPoint(.{ .x = 0, .y = 0, .z = 0 }, .{ .x = 0, .y = 0, .z = 10 }, sphere).?;
    try testing.expectApproxEqAbs(@as(f32, 0.4), hit.fraction, 1e-6);
    try testing.expectApproxEqAbs(@as(f32, -1), hit.normal.z, 1e-6);
    // A capsule upright from y = -1 to 1, radius 0.5: from the side, its cylinder at x = -0.5.
    const capsule = Placed.place(.{ .shape = .{ .capsule = .{ .radius = 0.5, .half_height = 1 } } }, .{ .x = 0, .y = 0, .z = 0 }, .identity, null);
    const side = castPoint(.{ .x = -3, .y = 0.7, .z = 0 }, .{ .x = 5, .y = 0, .z = 0 }, capsule).?;
    try testing.expectApproxEqAbs(@as(f32, 0.5), side.fraction, 1e-6);
    try testing.expectApproxEqAbs(@as(f32, -1), side.normal.x, 1e-6);
    // From above, its top at y = 1.5.
    const top = castPoint(.{ .x = 0, .y = 3, .z = 0 }, .{ .x = 0, .y = -3, .z = 0 }, capsule).?;
    try testing.expectApproxEqAbs(@as(f32, 0.5), top.fraction, 1e-6);
    try testing.expectApproxEqAbs(@as(f32, 1), top.normal.y, 1e-6);
    // A box turned a quarter about y: its faces still at ±1 along x.
    const box = Placed.place(.{ .shape = .{ .box = .{ .size = .{ .x = 2, .y = 2, .z = 2 } } } }, .{ .x = 0, .y = 0, .z = 0 }, math.Quat.fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, std.math.pi / 2.0), null);
    const face = castPoint(.{ .x = 4, .y = 0.3, .z = 0.2 }, .{ .x = -6, .y = 0, .z = 0 }, box).?;
    try testing.expectApproxEqAbs(@as(f32, 0.5), face.fraction, 1e-5);
    try testing.expectApproxEqAbs(@as(f32, 1), face.normal.x, 1e-5);
    // Starting inside: met at once, the way out the nearest face.
    const inside = castPoint(.{ .x = 0.2, .y = 0.9, .z = 0 }, .{ .x = 1, .y = 0, .z = 0 }, box).?;
    try testing.expectEqual(@as(f32, 0), inside.fraction);
    try testing.expectApproxEqAbs(@as(f32, 1), inside.normal.y, 1e-5);
    // Missing past an edge, and falling short.
    try testing.expect(castPoint(.{ .x = 4, .y = 1.01, .z = 0 }, .{ .x = -6, .y = 0, .z = 0 }, box) == null);
    try testing.expect(castPoint(.{ .x = 4, .y = 0, .z = 0 }, .{ .x = -2.9, .y = 0, .z = 0 }, box) == null);
}

fn randomPoint(random: std.Random, spread: f32) Vec3f {
    return .{ .x = (random.float(f32) - 0.5) * spread, .y = (random.float(f32) - 0.5) * spread, .z = (random.float(f32) - 0.5) * spread };
}

fn randomShape(random: std.Random, spread: f32) Placed {
    const collider: shapes.Collider = switch (random.uintLessThan(u8, 3)) {
        0 => .{ .shape = .{ .sphere = .{ .radius = 0.2 + random.float(f32) } } },
        1 => .{ .shape = .{ .capsule = .{ .radius = 0.2 + random.float(f32) * 0.5, .half_height = random.float(f32) } } },
        else => .{ .shape = .{ .box = .{ .size = .{ .x = 0.3 + random.float(f32) * 2, .y = 0.3 + random.float(f32) * 2, .z = 0.3 + random.float(f32) * 2 } } } },
    };
    return Placed.place(collider, randomPoint(random, spread), math.Quat.fromAxisAngle(randomPoint(random, 1), random.float(f32) * 6), null);
}

fn moved(shape: Placed, offset: Vec3f) Placed {
    return switch (shape) {
        .sphere => |s| .{ .sphere = .{ .center = add(s.center, offset), .radius = s.radius } },
        .capsule => |c| .{ .capsule = .{ .a = add(c.a, offset), .b = add(c.b, offset), .radius = c.radius } },
        .box => |b| .{ .box = .{ .center = add(b.center, offset), .axes = b.axes, .half_extents = b.half_extents } },
        .mesh => unreachable,
    };
}

test "a shape cast agrees with moving the shape along its path and asking the narrow phase" {
    var prng: std.Random.DefaultPrng = .init(31);
    const random = prng.random();
    var hits: usize = 0;
    for (0..300) |_| {
        const mover = randomShape(random, 2);
        const target = randomShape(random, 2);
        // From well away, toward the target and past it.
        const start = add(randomPoint(random, 12), .{ .x = 0, .y = 0, .z = 0 });
        const placed_mover = moved(mover, start);
        const motion = scale(sub(randomPoint(random, 1), start), 2);
        const found = cast(placed_mover, motion, target);
        // Stepped along the path: the first step that overlaps.
        const steps = 1500;
        var first: ?f32 = null;
        for (0..steps + 1) |step| {
            const t = @as(f32, @floatFromInt(step)) / steps;
            if (manifold.measureSeparation(moved(placed_mover, scale(motion, t)), target, 0) != null) {
                first = t;
                break;
            }
        }
        if (first) |t| {
            hits += 1;
            const met = found orelse return error.TestMissedAHit;
            // Never later than the first overlapping step, and not earlier than the step before it.
            try testing.expect(met.fraction <= t + 1e-4);
            try testing.expect(met.fraction >= t - 1.0 / @as(f32, steps) - 1e-3);
        } else if (found) |met| {
            // A graze between two steps, at most.
            try testing.expect(manifold.measureSeparation(moved(placed_mover, scale(motion, met.fraction + 1e-3)), target, 1e-3) != null);
        }
    }
    try testing.expect(hits > 60);
}

test "a shape cast through a mesh meets its nearest triangle" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const fixtures = @import("fixtures.zig");
    // A floor of two triangles on y = 0 from -2 to 2.
    const positions = [_][3]f32{ .{ -2, 0, -2 }, .{ 2, 0, 2 }, .{ -2, 0, 2 }, .{ 2, 0, -2 } };
    const triangles = [_][3]u32{ .{ 0, 1, 2 }, .{ 0, 3, 1 } };
    const parts = try fixtures.buildTree(arena.allocator(), try arena.allocator().dupe([3]f32, &positions), try arena.allocator().dupe([3]u32, &triangles), null);
    const floor = Placed.place(.{ .shape = .{ .mesh = .{ .mesh = .fromInt(0x00000000_0000_4000_8000_000000000001) } } }, .{ .x = 0, .y = 0, .z = 0 }, .identity, .{ .mesh = try fixtures.loaded(arena.allocator(), parts), .scale = .{ .x = 1, .y = 1, .z = 1 } });
    // A sphere of radius 0.5 dropped from y = 3: it meets the floor when its center is at 0.5.
    const ball = Placed.place(.{ .shape = .{ .sphere = .{ .radius = 0.5 } } }, .{ .x = 0.3, .y = 3, .z = -0.4 }, .identity, null);
    const hit = cast(ball, .{ .x = 0, .y = -5, .z = 0 }, floor).?;
    try testing.expectApproxEqAbs(@as(f32, 0.5), hit.fraction, 1e-4);
    try testing.expectApproxEqAbs(@as(f32, 1), hit.normal.y, 1e-3);
    // A ray from below meets it too, from its back.
    const ray = castPoint(.{ .x = 1, .y = -1, .z = 1.5 }, .{ .x = 0, .y = 2, .z = 0 }, floor).?;
    try testing.expectApproxEqAbs(@as(f32, 0.5), ray.fraction, 1e-5);
    try testing.expectApproxEqAbs(@as(f32, -1), ray.normal.y, 1e-5);
}

test "a shape resting on a floor casts up off it freely, and down into it is met at once" {
    const floor = Placed.place(.{ .shape = .{ .box = .{ .size = .{ .x = 10, .y = 1, .z = 10 } } } }, .{ .x = 0, .y = -0.5, .z = 0 }, .identity, null);
    const resting = Placed.place(.{ .shape = .{ .sphere = .{ .radius = 0.5 } } }, .{ .x = 0, .y = 0.5, .z = 0 }, .identity, null);
    try testing.expect(cast(resting, .{ .x = 0, .y = 1, .z = 0 }, floor) == null);
    try testing.expect(cast(resting, .{ .x = 1, .y = 0, .z = 0 }, floor) == null);
    const down = cast(resting, .{ .x = 0, .y = -1, .z = 0 }, floor).?;
    try testing.expectEqual(@as(f32, 0), down.fraction);
    try testing.expectApproxEqAbs(@as(f32, 1), down.normal.y, 1e-4);
}

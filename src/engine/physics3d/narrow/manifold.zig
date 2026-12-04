//! A contact manifold — how two convex shapes touch: one normal and up to four points — and the narrow
//! phase over every convex pair (`collide`). A face resting on a face touches at four corners, which is
//! what keeps a box still on a floor; a capsule lying on one, at two.

const std = @import("std");
const math = @import("math");
const utils = @import("utils");
const shapes = @import("../shapes.zig");
const rounded = @import("rounded.zig");
const box_box = @import("box_box.zig");

const Vec3f = math.Vec3f;
const Vector = math.Vector;
const Placed = shapes.Placed;

pub const Manifold = struct {
    /// From the first shape toward the second, unit length: the way the second is pushed.
    normal: Vec3f,
    points: utils.BoundedArray(Point, 4) = .{},

    pub const Point = struct {
        /// Midway between the two surfaces.
        position: Vec3f,
        /// How far the shapes overlap here, along the normal; below zero, the gap still between them
        /// — a speculative contact, which keeps them from closing it within the step.
        depth: f32,
        /// Which features of the two shapes made this point, the same while they keep touching the same
        /// way: what a contact carried across steps is matched by.
        id: u32,
    };

    /// The deepest point's depth.
    pub fn deepest(self: *const Manifold) f32 {
        var depth = -std.math.inf(f32);
        for (self.points.constSlice()) |point| depth = @max(depth, point.depth);
        return depth;
    }

    /// The same contact seen from the second shape: the normal turned round.
    pub fn flipped(self: Manifold) Manifold {
        var turned = self;
        turned.normal = Vector.mulScalar(self.normal, -1);
        return turned;
    }
};

/// How two placed shapes overlap, or `null` if they are apart. **Shapes that only touch do not
/// overlap**: a contact needs positive depth. Spheres, capsules and boxes: a mesh meets a shape as
/// several manifolds, one per way it pushes, which is the simulation's (`error.MeshShapeUnsupported`).
pub fn collide(first: Placed, second: Placed) error{MeshShapeUnsupported}!?Manifold {
    if (first == .mesh or second == .mesh) return error.MeshShapeUnsupported;
    return measureSeparation(first, second, 0);
}

/// Like `collide`, but also reports pairs apart by less than `margin`, as points of negative depth —
/// what a step closes exactly and no further. Both shapes are spheres, capsules or boxes; meshes are
/// `mesh/`'s.
pub fn measureSeparation(first: Placed, second: Placed, margin: f32) ?Manifold {
    return switch (first) {
        .sphere => |a| switch (second) {
            .sphere => |b| rounded.collideRounded(.{ .point = a.center }, a.radius, .{ .point = b.center }, b.radius, margin),
            .capsule => |b| rounded.collideRounded(.{ .point = a.center }, a.radius, .{ .segment = .{ b.a, b.b } }, b.radius, margin),
            .box => |b| rounded.collideRoundedBox(.{ .point = a.center }, a.radius, b, margin),
            .mesh => unreachable,
        },
        .capsule => |a| switch (second) {
            .sphere => |b| rounded.collideRounded(.{ .segment = .{ a.a, a.b } }, a.radius, .{ .point = b.center }, b.radius, margin),
            .capsule => |b| rounded.collideRounded(.{ .segment = .{ a.a, a.b } }, a.radius, .{ .segment = .{ b.a, b.b } }, b.radius, margin),
            .box => |b| rounded.collideRoundedBox(.{ .segment = .{ a.a, a.b } }, a.radius, b, margin),
            .mesh => unreachable,
        },
        .box => |a| switch (second) {
            .sphere => |b| flip(rounded.collideRoundedBox(.{ .point = b.center }, b.radius, a, margin)),
            .capsule => |b| flip(rounded.collideRoundedBox(.{ .segment = .{ b.a, b.b } }, b.radius, a, margin)),
            .box => |b| box_box.collideBoxes(a, b, margin),
            .mesh => unreachable,
        },
        .mesh => unreachable,
    };
}

fn flip(manifold: ?Manifold) ?Manifold {
    return if (manifold) |found| found.flipped() else null;
}

/// At most four of `points`, all in the plane square to `normal`, that cover the most area: the deepest,
/// the one farthest from it, the one farthest off the line between them, and the one farthest off it on
/// the other side — what keeps a face's contact as wide as the face. Fewer than five are kept as they are.
pub fn reduce(points: []const Manifold.Point, normal: Vec3f) utils.BoundedArray(Manifold.Point, 4) {
    var kept: utils.BoundedArray(Manifold.Point, 4) = .{};
    if (points.len <= 4) {
        kept.appendSlice(points) catch unreachable;
        return kept;
    }
    var first: usize = 0;
    for (points, 0..) |point, at| if (point.depth > points[first].depth) {
        first = at;
    };
    var second: usize = if (first == 0) 1 else 0;
    for (points, 0..) |point, at| {
        if (Vector.length(Vector.sub(point.position, points[first].position)) > Vector.length(Vector.sub(points[second].position, points[first].position))) second = at;
    }
    const a = points[first].position;
    const ab = Vector.sub(points[second].position, a);
    var third: ?usize = null;
    var third_area: f32 = 0;
    for (points, 0..) |point, at| {
        const area = Vector.dot(Vector.cross3(ab, Vector.sub(point.position, a)), normal);
        if (@abs(area) > @abs(third_area)) {
            third = at;
            third_area = area;
        }
    }
    kept.append(points[first]) catch unreachable;
    kept.append(points[second]) catch unreachable;
    const c = third orelse return kept;
    kept.append(points[c]) catch unreachable;
    var fourth: ?usize = null;
    var fourth_area: f32 = 0;
    for (points, 0..) |point, at| {
        const area = Vector.dot(Vector.cross3(ab, Vector.sub(point.position, a)), normal);
        // The other side of the line from the third.
        if (area * third_area < 0 and @abs(area) > @abs(fourth_area)) {
            fourth = at;
            fourth_area = area;
        }
    }
    if (fourth) |d| kept.append(points[d]) catch unreachable;
    return kept;
}

const testing = std.testing;

test {
    _ = @import("rounded.zig");
    _ = @import("box_box.zig");
}

fn place(collider: shapes.Collider, position: Vec3f, rotation: math.Quat) Placed {
    return Placed.place(collider, position, rotation, null);
}

fn randomPoint(random: std.Random, spread: f32) Vec3f {
    return .{ .x = (random.float(f32) - 0.5) * spread, .y = (random.float(f32) - 0.5) * spread, .z = (random.float(f32) - 0.5) * spread };
}

fn randomShape(random: std.Random) Placed {
    const collider: shapes.Collider = switch (random.uintLessThan(u8, 3)) {
        0 => .{ .shape = .{ .sphere = .{ .radius = 0.2 + random.float(f32) } } },
        1 => .{ .shape = .{ .capsule = .{ .radius = 0.2 + random.float(f32) * 0.6, .half_height = random.float(f32) } } },
        else => .{ .shape = .{ .box = .{ .size = .{ .x = 0.3 + random.float(f32) * 2, .y = 0.3 + random.float(f32) * 2, .z = 0.3 + random.float(f32) * 2 } } } },
    };
    return place(collider, randomPoint(random, 3), math.Quat.fromAxisAngle(randomPoint(random, 1), random.float(f32) * 6));
}

/// `shape` moved by `offset`.
fn moved(shape: Placed, offset: Vec3f) Placed {
    return switch (shape) {
        .sphere => |s| .{ .sphere = .{ .center = Vector.add(s.center, offset), .radius = s.radius } },
        .capsule => |c| .{ .capsule = .{ .a = Vector.add(c.a, offset), .b = Vector.add(c.b, offset), .radius = c.radius } },
        .box => |b| .{ .box = .{ .center = Vector.add(b.center, offset), .axes = b.axes, .half_extents = b.half_extents } },
        .mesh => unreachable,
    };
}

/// How far a point is inside `shape`: its depth below the surface, negative outside.
fn measureInside(shape: Placed, point: Vec3f) f32 {
    const closest = @import("closest.zig");
    return switch (shape) {
        .sphere => |s| s.radius - Vector.length(Vector.sub(point, s.center)),
        .capsule => |c| c.radius - Vector.length(Vector.sub(point, closest.closestOnSegment(point, c.a, c.b).point)),
        .box => |b| blk: {
            const on = closest.closestOnBox(point, b);
            const outside = Vector.length(Vector.sub(point, on));
            if (outside > 0) break :blk -outside;
            const local = Vector.sub(point, b.center);
            const room: Vec3f = .{
                .x = b.half_extents.x - @abs(Vector.dot(local, b.axes[0])),
                .y = b.half_extents.y - @abs(Vector.dot(local, b.axes[1])),
                .z = b.half_extents.z - @abs(Vector.dot(local, b.axes[2])),
            };
            break :blk @min(room.x, room.y, room.z);
        },
        .mesh => unreachable,
    };
}

test "any two convex shapes: moved apart along the normal by the depth, they no longer overlap; swapped, the normal turns round" {
    var prng: std.Random.DefaultPrng = .init(7);
    const random = prng.random();
    var touching: usize = 0;
    for (0..3000) |_| {
        const first = randomShape(random);
        const second = randomShape(random);
        const manifold = (try collide(first, second)) orelse continue;
        touching += 1;
        try testing.expectApproxEqAbs(@as(f32, 1), Vector.length(manifold.normal), 1e-4);
        try testing.expect(manifold.points.len > 0);
        const depth = manifold.deepest();
        try testing.expect(depth > 0);
        // Pushed apart by the depth and a hair more, nothing overlaps.
        const apart = moved(second, Vector.mulScalar(manifold.normal, depth + 2e-3));
        if (try collide(first, apart)) |still| {
            std.debug.print("still {d} after {d}\n", .{ still.deepest(), depth });
            return error.TestStillOverlapping;
        }
        // Each point midway between a point of one surface and the other surface: no farther outside
        // either shape than half its depth.
        for (manifold.points.constSlice()) |point| {
            try testing.expect(point.depth > 0 and point.depth <= depth + 1e-5);
            try testing.expect(measureInside(first, point.position) > -point.depth / 2 - 1e-3);
            try testing.expect(measureInside(second, point.position) > -point.depth / 2 - 1e-3);
        }
        const swapped = (try collide(second, first)).?;
        try testing.expect(Vector.dot(swapped.normal, manifold.normal) < -0.99);
        try testing.expectApproxEqAbs(depth, swapped.deepest(), 1e-3);
    }
    // Enough pairs touched to say something.
    try testing.expect(touching > 300);
}

test "a manifold's points keep their ids under a small move" {
    var prng: std.Random.DefaultPrng = .init(8);
    const random = prng.random();
    var compared: usize = 0;
    for (0..2000) |_| {
        const first = randomShape(random);
        const second = randomShape(random);
        const before = (try collide(first, second)) orelse continue;
        const nudge = randomPoint(random, 2e-4);
        const after = (try collide(first, moved(second, nudge))) orelse continue;
        if (before.points.len != after.points.len) continue;
        compared += 1;
        // Each point its own features.
        for (before.points.constSlice(), 0..) |point, at| for (before.points.constSlice()[at + 1 ..]) |other| {
            try testing.expect(point.id != other.id);
        };
        // The same features touch the same way: the same ids, each at nearly the same place.
        for (before.points.constSlice()) |point| {
            var found = false;
            for (after.points.constSlice()) |other| if (other.id == point.id) {
                found = true;
                try testing.expect(Vector.length(Vector.sub(other.position, point.position)) < 1e-2);
            };
            try testing.expect(found);
        }
    }
    try testing.expect(compared > 200);
}

test "a mesh is refused by name either way round: it meets a shape as several manifolds" {
    const ball = place(.{ .shape = .{ .sphere = .{} } }, .{ .x = 0, .y = 0, .z = 0 }, .identity);
    // Never read: the refusal is by the shape's kind alone.
    const ground: Placed = .{ .mesh = .{ .mesh = undefined, .placement = undefined, .inverse = undefined, .mirrored = false } };
    try testing.expectError(error.MeshShapeUnsupported, collide(ball, ground));
    try testing.expectError(error.MeshShapeUnsupported, collide(ground, ball));
}

test "a gap within the margin is a speculative contact, of negative depth; a wider one is none" {
    const floor = place(.{ .shape = .{ .box = .{ .size = .{ .x = 10, .y = 1, .z = 10 } } } }, .{ .x = 0, .y = -0.5, .z = 0 }, .identity);
    const ball = place(.{ .shape = .{ .sphere = .{ .radius = 0.5 } } }, .{ .x = 0, .y = 0.6, .z = 0 }, .identity);
    const close = measureSeparation(ball, floor, 0.2).?;
    try testing.expectApproxEqAbs(@as(f32, -0.1), close.deepest(), 1e-5);
    try testing.expect((try collide(ball, floor)) == null);
    try testing.expect(measureSeparation(ball, floor, 0.05) == null);
}

test "a box twisted on another touches at four of the eight corners where they overlap, the deepest and most of the area" {
    const lower = place(.{ .shape = .{ .box = .{} } }, .{ .x = 0, .y = 0, .z = 0 }, .identity);
    // Twisted an eighth about y and tipped a little, so one side sinks deeper.
    const upper = place(.{ .shape = .{ .box = .{} } }, .{ .x = 0, .y = 0.95, .z = 0 }, math.Quat.fromAxisAngle(.{ .x = 0.05, .y = 1, .z = 0 }, std.math.pi / 4.0));
    const manifold = (try collide(lower, upper)).?;
    try testing.expectEqual(@as(usize, 4), manifold.points.len);
    // Where two unit squares an eighth apart overlap is an octagon of area 2(√2 - 1) ≈ 0.83; four of its
    // corners, the widest spread, cover a square of half its diagonal squared — 2 · 0.54² ≈ 0.59.
    const kept = manifold.points.constSlice();
    var center: Vec3f = .{ .x = 0, .y = 0, .z = 0 };
    for (kept) |point| center = Vector.add(center, Vector.mulScalar(point.position, 0.25));
    var sorted: [4]Manifold.Point = kept[0..4].*;
    std.mem.sort(Manifold.Point, &sorted, center, struct {
        fn lessThan(middle: Vec3f, a: Manifold.Point, b: Manifold.Point) bool {
            return std.math.atan2(a.position.z - middle.z, a.position.x - middle.x) < std.math.atan2(b.position.z - middle.z, b.position.x - middle.x);
        }
    }.lessThan);
    var area: f32 = 0;
    for (sorted, 0..) |point, at| {
        const next = sorted[(at + 1) % 4];
        area += point.position.x * next.position.z - next.position.x * point.position.z;
    }
    try testing.expect(@abs(area) / 2 > 0.5);
    // The deepest corner is among them.
    var deepest: f32 = 0;
    for (kept) |point| deepest = @max(deepest, point.depth);
    try testing.expect(deepest > 0.06);
}

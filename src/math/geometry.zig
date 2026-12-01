const std = @import("std");
const Vector = @import("vector.zig");
const Vec2 = Vector.Vec2;
const rotate = @import("transform.zig").rotate;
const Vec3 = Vector.Vec3;

const Vec2f = Vec2(f32);

pub const Dimension = enum {
    @"2d",
    @"3d",
};

pub fn Size2D(comptime T: type) type {
    return struct {
        width: T,
        height: T,

        pub fn eql(self: @This(), other: @This()) bool {
            return self.width == other.width and self.height == other.height;
        }
    };
}

pub const Size2Du = Size2D(u32);
pub const Size2Df = Size2D(f32);

pub fn AABB2(comptime T: type) type {
    if (comptime !isNumericType(T)) {
        @compileError("AABB2 can only be instantiated with numeric types");
    }
    return struct {
        min: Vec2(T),
        max: Vec2(T),

        /// Whether the two boxes share any area.
        ///
        /// Inclusive on the touching edge: boxes that only graze count as overlapping. View culling
        /// relies on it — wrong in the generous direction costs one quad's write, wrong in the other
        /// a visible hole.
        pub fn overlaps(self: @This(), other: @This()) bool {
            return self.min.x <= other.max.x and self.max.x >= other.min.x and
                self.min.y <= other.max.y and self.max.y >= other.min.y;
        }

        /// Nothing yet: `extend` by any point makes it that point. Floats only, since only they have an
        /// infinity to start from.
        pub const empty: @This() = blk: {
            if (@typeInfo(T) != .float) @compileError("AABB2.empty needs a float type");
            const inf = std.math.inf(T);
            break :blk .{ .min = .{ .x = inf, .y = inf }, .max = .{ .x = -inf, .y = -inf } };
        };

        /// Whether nothing was ever added — still `empty`.
        pub fn isEmpty(self: @This()) bool {
            return self.min.x > self.max.x or self.min.y > self.max.y;
        }

        /// Whether `point` is in the box, edges included.
        pub fn contains(self: @This(), point: Vec2(T)) bool {
            return point.x >= self.min.x and point.x <= self.max.x and point.y >= self.min.y and point.y <= self.max.y;
        }

        /// The box grown to hold `point` too: bounds gathered point by point, from `empty`.
        pub fn extend(self: @This(), point: Vec2(T)) @This() {
            return .{
                .min = .{ .x = @min(self.min.x, point.x), .y = @min(self.min.y, point.y) },
                .max = .{ .x = @max(self.max.x, point.x), .y = @max(self.max.y, point.y) },
            };
        }

        /// The box grown to hold all of `other` too. Merging `empty` changes nothing.
        pub fn merge(self: @This(), other: @This()) @This() {
            return .{
                .min = .{ .x = @min(self.min.x, other.min.x), .y = @min(self.min.y, other.min.y) },
                .max = .{ .x = @max(self.max.x, other.max.x), .y = @max(self.max.y, other.max.y) },
            };
        }
    };
}

pub fn AABB3(comptime T: type) type {
    if (comptime !isNumericType(T)) {
        @compileError("AABB3 can only be instantiated with numeric types");
    }
    return struct {
        min: Vector.Vec3(T),
        max: Vector.Vec3(T),
    };
}

/// A ray: from `origin`, along `direction`, which need not be unit length. A point on it is
/// `origin + direction·t`, and what the intersections return is that `t` — a distance in lengths of
/// `direction`, so a ray carried into another space by an affine map, its direction with it, meets
/// what it meets there at the same `t`.
pub fn Ray3(comptime T: type) type {
    if (@typeInfo(T) != .float) @compileError("Ray3 is of floats");
    return struct {
        const Self = @This();
        const V = Vector.Vec3(T);

        origin: V,
        direction: V,

        /// The point `t` lengths of the direction along the ray.
        pub fn pointAt(self: Self, t: T) V {
            return Vector.add(self.origin, Vector.mulScalar(self.direction, t));
        }

        /// Where the ray enters `box`, as its `t`: 0 when it starts inside, `null` when it misses or
        /// the box is behind it. A ray along a face's plane meets the box only if it lies within it.
        pub fn intersectBox(self: Self, box: AABB3(T)) ?T {
            var near: T = 0;
            var far: T = std.math.inf(T);
            inline for (.{ "x", "y", "z" }) |axis| {
                const o = @field(self.origin, axis);
                const d = @field(self.direction, axis);
                const lo = @field(box.min, axis);
                const hi = @field(box.max, axis);
                if (d == 0) {
                    if (o < lo or o > hi) return null;
                } else {
                    const a = (lo - o) / d;
                    const b = (hi - o) / d;
                    near = @max(near, @min(a, b));
                    far = @min(far, @max(a, b));
                    if (near > far) return null;
                }
            }
            return near;
        }

        /// Where the ray meets the triangle `a`, `b`, `c`, as its `t`, from either side; `null` when it
        /// misses, passes it parallel, or the triangle is behind it. Möller and Trumbore's test: the
        /// hit's place in the triangle solved directly, with no plane made first.
        pub fn intersectTriangle(self: Self, a: V, b: V, c: V) ?T {
            const ab = Vector.sub(b, a);
            const ac = Vector.sub(c, a);
            const p = Vector.cross3(self.direction, ac);
            const determinant = Vector.dot(ab, p);
            // Parallel to the triangle's plane, or the triangle has no area.
            if (@abs(determinant) < std.math.floatEps(T) * Vector.length(ab) * Vector.length(ac) * Vector.length(self.direction)) return null;
            const inverse = 1 / determinant;
            const from_a = Vector.sub(self.origin, a);
            const u = Vector.dot(from_a, p) * inverse;
            if (u < 0 or u > 1) return null;
            const q = Vector.cross3(from_a, ab);
            const v = Vector.dot(self.direction, q) * inverse;
            if (v < 0 or u + v > 1) return null;
            const t = Vector.dot(ac, q) * inverse;
            return if (t >= 0) t else null;
        }
    };
}

pub fn Rect(comptime O: type, E: type) type {
    return struct {
        origin: Vec2(O),
        size: Size2D(E),
    };
}

pub fn Bounds(comptime T: type) type {
    return struct {
        min: T,
        max: T,
    };
}

pub const Viewport = struct {
    area: Rectf,
    depth: Bounds(f32),
};

pub const Recti = Rect(i32, u32);
pub const Rectf = Rect(f32, f32);

pub const Quad2D = [4]Vec2(f32);
pub const Quad3D = [4]Vec3(f32);

/// A circle as `points.len` points evenly round it, from its rightmost and anticlockwise, written into
/// `points` and returned: what an outline of a round thing goes through — a collider, a light's reach.
pub fn outlineCircle(center: Vec2f, radius: f32, points: []Vec2f) []Vec2f {
    for (points, 0..) |*point, index| {
        const angle = std.math.tau * @as(f32, @floatFromInt(index)) / @as(f32, @floatFromInt(points.len));
        const spoke = rotate(.{ .x = radius, .y = 0 }, angle);
        point.* = .{ .x = center.x + spoke.x, .y = center.y + spoke.y };
    }
    return points;
}

fn isNumericType(comptime T: type) bool {
    const info = @typeInfo(T);
    return info == .int or info == .float;
}

test "a box gathered point by point holds every point and nothing more" {
    var box = AABB2(f32).empty;
    try std.testing.expect(box.isEmpty());
    for ([_]Vec2f{ .{ .x = 1, .y = -2 }, .{ .x = -3, .y = 4 }, .{ .x = 0, .y = 0 } }) |point| box = box.extend(point);
    try std.testing.expect(!box.isEmpty());
    try std.testing.expectEqual(Vec2f{ .x = -3, .y = -2 }, box.min);
    try std.testing.expectEqual(Vec2f{ .x = 1, .y = 4 }, box.max);
}

test "two boxes merge into exactly the box around both, and an empty one adds nothing" {
    const left: AABB2(f32) = .{ .min = .{ .x = -4, .y = 1 }, .max = .{ .x = -2, .y = 5 } };
    const right: AABB2(f32) = .{ .min = .{ .x = 3, .y = -1 }, .max = .{ .x = 6, .y = 2 } };
    const both = left.merge(right);
    try std.testing.expectEqual(Vec2f{ .x = -4, .y = -1 }, both.min);
    try std.testing.expectEqual(Vec2f{ .x = 6, .y = 5 }, both.max);
    // Catches a merge through `extend` by the other's corners, which an empty box's infinities
    // stretch to cover everything.
    try std.testing.expectEqual(left, left.merge(AABB2(f32).empty));
    try std.testing.expectEqual(left, AABB2(f32).empty.merge(left));
}

test "a box contains what is inside it and on its edges, and nothing past them" {
    const box: AABB2(f32) = .{ .min = .{ .x = -1, .y = 0 }, .max = .{ .x = 2, .y = 3 } };
    try std.testing.expect(box.contains(.{ .x = 0, .y = 1 }));
    try std.testing.expect(box.contains(.{ .x = -1, .y = 3 }));
    try std.testing.expect(!box.contains(.{ .x = 2.01, .y = 1 }));
    try std.testing.expect(!box.contains(.{ .x = 0, .y = -0.01 }));
    try std.testing.expect(!AABB2(f32).empty.contains(.{ .x = 0, .y = 0 }));
}

test "a ray enters a box at its near face, from inside at 0, and misses past an edge or behind it" {
    const R = Ray3(f32);
    const box: AABB3(f32) = .{ .min = .{ .x = -1, .y = -1, .z = 2 }, .max = .{ .x = 1, .y = 1, .z = 4 } };
    // Along +z from the origin, a direction two long: the near face at z 2 is t 1.
    try std.testing.expectEqual(@as(?f32, 1), (R{ .origin = .{ .x = 0.5, .y = -0.5, .z = 0 }, .direction = .{ .x = 0, .y = 0, .z = 2 } }).intersectBox(box));
    // Slanted: entering through the side face x = -1 at t 3, where z is 3, inside.
    try std.testing.expectEqual(@as(?f32, 3), (R{ .origin = .{ .x = -4, .y = 0, .z = 0 }, .direction = .{ .x = 1, .y = 0, .z = 1 } }).intersectBox(box));
    // The same slant passing above the box's top edge: x reaches -1 at z 3 with y already past 1.
    try std.testing.expectEqual(@as(?f32, null), (R{ .origin = .{ .x = -4, .y = 0, .z = 0 }, .direction = .{ .x = 1, .y = 0.5, .z = 1 } }).intersectBox(box));
    // Back along -z from beyond the box: its far face at z 4 is now the near one, t 2.
    try std.testing.expectEqual(@as(?f32, 2), (R{ .origin = .{ .x = 0, .y = 0, .z = 6 }, .direction = .{ .x = 0, .y = 0, .z = -1 } }).intersectBox(box));
    try std.testing.expectEqual(@as(?f32, 0), (R{ .origin = .{ .x = 0, .y = 0, .z = 3 }, .direction = .{ .x = 0, .y = 1, .z = 0 } }).intersectBox(box));
    try std.testing.expectEqual(@as(?f32, null), (R{ .origin = .{ .x = 0, .y = 0, .z = 6 }, .direction = .{ .x = 0, .y = 0, .z = 1 } }).intersectBox(box));
    // Along a face's plane: inside its span it meets, a hair outside it does not.
    try std.testing.expectEqual(@as(?f32, 2), (R{ .origin = .{ .x = 1, .y = 0, .z = 0 }, .direction = .{ .x = 0, .y = 0, .z = 1 } }).intersectBox(box));
    try std.testing.expectEqual(@as(?f32, null), (R{ .origin = .{ .x = 1.001, .y = 0, .z = 0 }, .direction = .{ .x = 0, .y = 0, .z = 1 } }).intersectBox(box));
}

test "a ray meets a triangle inside it from either side, and misses past an edge or behind it" {
    const R = Ray3(f32);
    // A right triangle in the plane z = 5, its corners at (0,0), (2,0) and (0,2).
    const a: Vector.Vec3(f32) = .{ .x = 0, .y = 0, .z = 5 };
    const b: Vector.Vec3(f32) = .{ .x = 2, .y = 0, .z = 5 };
    const c: Vector.Vec3(f32) = .{ .x = 0, .y = 2, .z = 5 };
    const down: R = .{ .origin = .{ .x = 0.5, .y = 0.5, .z = 0 }, .direction = .{ .x = 0, .y = 0, .z = 1 } };
    try std.testing.expectApproxEqAbs(@as(f32, 5), down.intersectTriangle(a, b, c).?, 1e-6);
    // From the other side, and wound the other way: the same hit.
    const up: R = .{ .origin = .{ .x = 0.5, .y = 0.5, .z = 10 }, .direction = .{ .x = 0, .y = 0, .z = -0.5 } };
    try std.testing.expectApproxEqAbs(@as(f32, 10), up.intersectTriangle(a, c, b).?, 1e-6);
    // Just past the long edge x + y = 2, and just inside it.
    try std.testing.expectEqual(@as(?f32, null), (R{ .origin = .{ .x = 1.01, .y = 1, .z = 0 }, .direction = .{ .x = 0, .y = 0, .z = 1 } }).intersectTriangle(a, b, c));
    try std.testing.expect((R{ .origin = .{ .x = 0.99, .y = 1, .z = 0 }, .direction = .{ .x = 0, .y = 0, .z = 1 } }).intersectTriangle(a, b, c) != null);
    // Past either short edge.
    try std.testing.expectEqual(@as(?f32, null), (R{ .origin = .{ .x = -0.01, .y = 1, .z = 0 }, .direction = .{ .x = 0, .y = 0, .z = 1 } }).intersectTriangle(a, b, c));
    try std.testing.expectEqual(@as(?f32, null), (R{ .origin = .{ .x = 1, .y = -0.01, .z = 0 }, .direction = .{ .x = 0, .y = 0, .z = 1 } }).intersectTriangle(a, b, c));
    // Behind the ray, and parallel to the plane.
    try std.testing.expectEqual(@as(?f32, null), (R{ .origin = .{ .x = 0.5, .y = 0.5, .z = 6 }, .direction = .{ .x = 0, .y = 0, .z = 1 } }).intersectTriangle(a, b, c));
    try std.testing.expectEqual(@as(?f32, null), (R{ .origin = .{ .x = 0.5, .y = 0.5, .z = 5 }, .direction = .{ .x = 1, .y = 0, .z = 0 } }).intersectTriangle(a, b, c));
    // The point it names is on the triangle.
    const hit = down.pointAt(down.intersectTriangle(a, b, c).?);
    try std.testing.expectApproxEqAbs(@as(f32, 5), hit.z, 1e-6);
}

const std = @import("std");
const Vector = @import("vector.zig");
const Matrix = @import("matrix.zig");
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
        const Self = @This();
        const V = Vector.Vec3(T);

        min: V,
        max: V,

        /// Whether the two boxes share any volume. Inclusive on the touching face, as `AABB2.overlaps`.
        pub fn overlaps(self: Self, other: Self) bool {
            return self.min.x <= other.max.x and self.max.x >= other.min.x and
                self.min.y <= other.max.y and self.max.y >= other.min.y and
                self.min.z <= other.max.z and self.max.z >= other.min.z;
        }

        /// Nothing yet: `extend` by any point makes it that point. Floats only, since only they have an
        /// infinity to start from.
        pub const empty: Self = blk: {
            if (@typeInfo(T) != .float) @compileError("AABB3.empty needs a float type");
            const inf = std.math.inf(T);
            break :blk .{ .min = .{ .x = inf, .y = inf, .z = inf }, .max = .{ .x = -inf, .y = -inf, .z = -inf } };
        };

        /// Whether nothing was ever added — still `empty`.
        pub fn isEmpty(self: Self) bool {
            return self.min.x > self.max.x or self.min.y > self.max.y or self.min.z > self.max.z;
        }

        /// Whether `point` is in the box, faces included.
        pub fn contains(self: Self, point: V) bool {
            return point.x >= self.min.x and point.x <= self.max.x and
                point.y >= self.min.y and point.y <= self.max.y and
                point.z >= self.min.z and point.z <= self.max.z;
        }

        /// Whether all of `other` is in the box, faces included. An empty `other` is in any box.
        pub fn containsBox(self: Self, other: Self) bool {
            return other.isEmpty() or (self.contains(other.min) and self.contains(other.max));
        }

        /// The box grown to hold `point` too: bounds gathered point by point, from `empty`.
        pub fn extend(self: Self, point: V) Self {
            return .{
                .min = .{ .x = @min(self.min.x, point.x), .y = @min(self.min.y, point.y), .z = @min(self.min.z, point.z) },
                .max = .{ .x = @max(self.max.x, point.x), .y = @max(self.max.y, point.y), .z = @max(self.max.z, point.z) },
            };
        }

        /// The box grown to hold all of `other` too. Merging `empty` changes nothing.
        pub fn merge(self: Self, other: Self) Self {
            return .{
                .min = .{ .x = @min(self.min.x, other.min.x), .y = @min(self.min.y, other.min.y), .z = @min(self.min.z, other.min.z) },
                .max = .{ .x = @max(self.max.x, other.max.x), .y = @max(self.max.y, other.max.y), .z = @max(self.max.z, other.max.z) },
            };
        }

        /// The box grown by `margin` on every side — a negative one shrinks it.
        pub fn expand(self: Self, margin: T) Self {
            return .{ .min = Vector.subScalar(self.min, margin), .max = Vector.addScalar(self.max, margin) };
        }

        /// The area of the box's six faces.
        pub fn surfaceArea(self: Self) T {
            const size = Vector.sub(self.max, self.min);
            return 2 * (size.x * size.y + size.y * size.z + size.z * size.x);
        }

        /// The box round this one placed by the affine `placement` — tight round the placed box, which
        /// a turn makes no longer square to the axes. Each axis of the result reaches as far as the
        /// placed box's half extents do along it, summed over its three edges.
        pub fn placed(self: Self, placement: Matrix.Mat(4, 4, T)) Self {
            const center: @Vector(4, T) = .{ (self.min.x + self.max.x) / 2, (self.min.y + self.max.y) / 2, (self.min.z + self.max.z) / 2, 1 };
            const half: [3]T = .{ (self.max.x - self.min.x) / 2, (self.max.y - self.min.y) / 2, (self.max.z - self.min.z) / 2 };
            var moved: @Vector(4, T) = placement[3];
            var reach: @Vector(4, T) = @splat(0);
            inline for (0..3) |axis| {
                moved += placement[axis] * @as(@Vector(4, T), @splat(center[axis]));
                reach += @abs(placement[axis]) * @as(@Vector(4, T), @splat(half[axis]));
            }
            return .{
                .min = .{ .x = moved[0] - reach[0], .y = moved[1] - reach[1], .z = moved[2] - reach[2] },
                .max = .{ .x = moved[0] + reach[0], .y = moved[1] + reach[1], .z = moved[2] + reach[2] },
            };
        }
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

/// A circle as `points.len` points evenly round it, from its rightmost and counterclockwise, written into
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

test "a 3D box gathered point by point holds every point and nothing more, and merges as 2D's does" {
    const B = AABB3(f32);
    var box = B.empty;
    try std.testing.expect(box.isEmpty());
    const points = [_]Vec3(f32){ .{ .x = 1, .y = -2, .z = 0.5 }, .{ .x = -3, .y = 4, .z = 2 }, .{ .x = 0, .y = 0, .z = -1 } };
    for (points) |point| box = box.extend(point);
    try std.testing.expect(!box.isEmpty());
    try std.testing.expectEqual(Vec3(f32){ .x = -3, .y = -2, .z = -1 }, box.min);
    try std.testing.expectEqual(Vec3(f32){ .x = 1, .y = 4, .z = 2 }, box.max);
    for (points) |point| try std.testing.expect(box.contains(point));
    try std.testing.expect(!box.contains(.{ .x = 0, .y = 0, .z = 2.01 }));
    try std.testing.expect(!box.contains(.{ .x = 0, .y = -2.01, .z = 0 }));
    try std.testing.expectEqual(box, box.merge(B.empty));
    try std.testing.expectEqual(box, B.empty.merge(box));
    const other: B = .{ .min = .{ .x = 5, .y = -6, .z = 0 }, .max = .{ .x = 6, .y = -5, .z = 9 } };
    const both = box.merge(other);
    try std.testing.expectEqual(Vec3(f32){ .x = -3, .y = -6, .z = -1 }, both.min);
    try std.testing.expectEqual(Vec3(f32){ .x = 6, .y = 4, .z = 9 }, both.max);
    try std.testing.expect(both.containsBox(box) and both.containsBox(other) and !box.containsBox(both));
    try std.testing.expect(box.containsBox(B.empty));
}

test "3D boxes overlap when they share a face or more, along each axis alone" {
    const B = AABB3(f32);
    const box: B = .{ .min = .{ .x = 0, .y = 0, .z = 0 }, .max = .{ .x = 1, .y = 1, .z = 1 } };
    try std.testing.expect(box.overlaps(.{ .min = .{ .x = 1, .y = 0.5, .z = 0.5 }, .max = .{ .x = 2, .y = 2, .z = 2 } }));
    // Apart along exactly one axis at a time: x, then y, then z.
    try std.testing.expect(!box.overlaps(.{ .min = .{ .x = 1.01, .y = 0, .z = 0 }, .max = .{ .x = 2, .y = 1, .z = 1 } }));
    try std.testing.expect(!box.overlaps(.{ .min = .{ .x = 0, .y = -2, .z = 0 }, .max = .{ .x = 1, .y = -0.01, .z = 1 } }));
    try std.testing.expect(!box.overlaps(.{ .min = .{ .x = 0, .y = 0, .z = 1.01 }, .max = .{ .x = 1, .y = 1, .z = 2 } }));
}

test "a box expanded grows every side by the margin, and its surface area counts six faces" {
    const box: AABB3(f32) = .{ .min = .{ .x = 0, .y = 0, .z = 0 }, .max = .{ .x = 1, .y = 2, .z = 3 } };
    // 2·(1·2 + 2·3 + 3·1) = 22.
    try std.testing.expectEqual(@as(f32, 22), box.surfaceArea());
    const grown = box.expand(0.5);
    try std.testing.expectEqual(Vec3(f32){ .x = -0.5, .y = -0.5, .z = -0.5 }, grown.min);
    try std.testing.expectEqual(Vec3(f32){ .x = 1.5, .y = 2.5, .z = 3.5 }, grown.max);
}

test "a placed box holds every placed corner and touches the farthest along each axis" {
    const Transform3D = @import("Transform3D.zig");
    const Quat = @import("Quat.zig");
    var prng: std.Random.DefaultPrng = .init(3);
    const random = prng.random();
    for (0..200) |_| {
        const low: Vec3(f32) = .{ .x = random.float(f32) * 4 - 2, .y = random.float(f32) * 4 - 2, .z = random.float(f32) * 4 - 2 };
        const box: AABB3(f32) = .{ .min = low, .max = .{ .x = low.x + random.float(f32) * 3, .y = low.y + random.float(f32) * 3, .z = low.z + random.float(f32) * 3 } };
        const placement: Transform3D = .{
            .position = .{ .x = random.float(f32) * 10 - 5, .y = random.float(f32) * 10 - 5, .z = random.float(f32) * 10 - 5 },
            .rotation = Quat.fromAxisAngle(.{ .x = random.float(f32) - 0.5, .y = random.float(f32) - 0.5, .z = random.float(f32) - 0.5 }, random.float(f32) * 6),
            // Mirrored on some axes, as an entity's scale may be.
            .scale = .{ .x = random.float(f32) * 4 - 2, .y = random.float(f32) * 4 - 2, .z = random.float(f32) * 4 - 2 },
        };
        const around = box.placed(placement.mat4());
        var corners = AABB3(f32).empty;
        for (0..8) |corner| {
            const local: Vec3(f32) = .{
                .x = if (corner & 1 != 0) box.max.x else box.min.x,
                .y = if (corner & 2 != 0) box.max.y else box.min.y,
                .z = if (corner & 4 != 0) box.max.z else box.min.z,
            };
            corners = corners.extend(placement.apply(local));
        }
        // Tight: the box round the placed corners, within rounding.
        inline for (.{ "x", "y", "z" }) |axis| {
            try std.testing.expectApproxEqAbs(@field(corners.min, axis), @field(around.min, axis), 1e-4);
            try std.testing.expectApproxEqAbs(@field(corners.max, axis), @field(around.max, axis), 1e-4);
        }
    }
}

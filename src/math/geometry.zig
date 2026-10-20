const std = @import("std");
const Vector = @import("vector.zig");
const Vec2 = Vector.Vec2;
const rotate = @import("transform.zig").rotate;
const Vec3 = Vector.Vec3;

const Vec2f = Vec2(f32);
const Vec2i = Vec2(i32);

const assert = std.debug.assert;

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
        /// Inclusive on the touching edge: boxes that only graze count as overlapping. The caller
        /// this exists for is view culling, where being wrong in the generous direction costs one
        /// quad's write and being wrong in the other direction is a visible hole.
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

        /// The box grown to hold `point` too: bounds gathered point by point, the hand-written
        /// min/max pair every caller wrote.
        pub fn extend(self: @This(), point: Vec2(T)) @This() {
            return .{
                .min = .{ .x = @min(self.min.x, point.x), .y = @min(self.min.y, point.y) },
                .max = .{ .x = @max(self.max.x, point.x), .y = @max(self.max.y, point.y) },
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

pub fn quad2FromRect(rect: Rect(f32, f32)) Quad2D {
    return .{
        .{ .x = rect.origin.x, .y = rect.origin.y },
        .{ .x = rect.origin.x + rect.size.width, .y = rect.origin.y },
        .{ .x = rect.origin.x + rect.size.width, .y = rect.origin.y + rect.size.height },
        .{ .x = rect.origin.x, .y = rect.origin.y + rect.size.height },
    };
}

pub fn quad2FromAABB(aabb: AABB2(f32)) Quad2D {
    return .{
        .{ .x = aabb.min.x, .y = aabb.min.y },
        .{ .x = aabb.max.x, .y = aabb.min.y },
        .{ .x = aabb.max.x, .y = aabb.max.y },
        .{ .x = aabb.min.x, .y = aabb.max.y },
    };
}

pub fn aabb2FromQuad(quad: Quad2D) AABB2(f32) {
    var result: AABB2(f32) = .{
        .min = .{ .x = quad[0].x, .y = quad[0].y },
        .max = .{ .x = quad[0].x, .y = quad[0].y },
    };

    for (quad[1..]) |point| {
        result.min.x = @min(result.min.x, point.x);
        result.min.y = @min(result.min.y, point.y);
        result.max.x = @max(result.max.x, point.x);
        result.max.y = @max(result.max.y, point.y);
    }

    return result;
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

test "a box contains what is inside it and on its edges, and nothing past them" {
    const box: AABB2(f32) = .{ .min = .{ .x = -1, .y = 0 }, .max = .{ .x = 2, .y = 3 } };
    try std.testing.expect(box.contains(.{ .x = 0, .y = 1 }));
    try std.testing.expect(box.contains(.{ .x = -1, .y = 3 }));
    try std.testing.expect(!box.contains(.{ .x = 2.01, .y = 1 }));
    try std.testing.expect(!box.contains(.{ .x = 0, .y = -0.01 }));
    try std.testing.expect(!AABB2(f32).empty.contains(.{ .x = 0, .y = 0 }));
}

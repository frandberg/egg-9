const std = @import("std");
const Vector = @import("Vector.zig");
const Vec2 = Vector.Vec2;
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
        /// quad's vertex write and being wrong in the other direction is a visible hole.
        pub fn overlaps(self: @This(), other: @This()) bool {
            return self.min.x <= other.max.x and self.max.x >= other.min.x and
                self.min.y <= other.max.y and self.max.y >= other.min.y;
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

pub fn quad2FromRect(rect: Rect(f32)) Quad2D {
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

pub fn edge2D(a: Vec2f, b: Vec2f, p: Vec2f) f32 {
    const ab: Vec2f = Vector.sub(a, b);
    const ap: Vec2f = Vector.sub(a, p);
    return signedArea2D(ab, ap);
}

pub fn signedArea2D(a: Vec2f, b: Vec2f) f32 {
    return a.x * b.y - a.y * b.x;
}

pub fn barycentricInterpolate(comptime T: type, a: T, b: T, c: T, bary_weights: [3]Vector.ElemT(T)) T {
    Vector.validateVector(T);
    if (@typeInfo(Vector.ElemT(T)) != .float) {
        @compileError("Barycentric interpolation requires floating point element type");
    }
    return Vector.add(
        Vector.add(
            Vector.mulScalar(a, bary_weights[0]),
            Vector.mulScalar(b, bary_weights[1]),
        ),
        Vector.mulScalar(c, bary_weights[2]),
    );
}

fn isNumericType(comptime T: type) bool {
    const info = @typeInfo(T);
    return info == .int or info == .float;
}

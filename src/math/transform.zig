const Vector = @import("vector.zig");
const Matrix = @import("matrix.zig");
const Geometry = @import("geometry.zig");
const std = @import("std");

const Vec = Vector.Vec;

const Vec2f = Vec(2, f32);
const Vec3f = Vec(3, f32);
const Mat4f = Matrix.Mat4f;
const AABB2f = Geometry.AABB2(f32);

/// `v` turned anticlockwise by `angle` radians about the origin.
///
/// **The one place a 2D turn is written.** It was spelled out by hand at eight sites — a sprite's trim
/// offset, a collider's, a tile's, a cell's centre and its inverse, an outline's corners, a body's up,
/// the editor's carried selection — each `x·cos − y·sin` in its own order of operations, so they could
/// disagree in the last bit, and one sign typed the other way round would turn its thing clockwise.
pub fn rotate(v: Vec2f, angle: f32) Vec2f {
    const c = @cos(angle);
    const s = @sin(angle);
    return .{ .x = v.x * c - v.y * s, .y = v.x * s + v.y * c };
}

pub const Transform2D = struct {
    translation: Vec3f,
    scale: Vec2f,
    rotation: f32,

    pub const identity = Transform2D{
        .translation = .{ .x = 0.0, .y = 0.0, .z = 0.0 },
        .scale = .{ .x = 1.0, .y = 1.0 },
        .rotation = 0.0,
    };

    pub fn mat4(self: Transform2D) Mat4f {
        const c = @cos(self.rotation);
        const s = @sin(self.rotation);

        return .{
            .{ c * self.scale.x, s * self.scale.x, 0.0, 0.0 },
            .{ -s * self.scale.y, c * self.scale.y, 0.0, 0.0 },
            .{ 0.0, 0.0, 1.0, 0.0 },
            .{ self.translation.x, self.translation.y, self.translation.z, 1.0 },
        };
    }

    /// A point in this transform's local space into the world: scaled, then turned, then moved — what
    /// `mat4` does to a point, without the z. The unit quad's corners are local `(±0.5, ±0.5)`.
    pub fn apply(self: Transform2D, local: Vec2f) Vec2f {
        const turned = rotate(.{ .x = local.x * self.scale.x, .y = local.y * self.scale.y }, self.rotation);
        return .{ .x = self.translation.x + turned.x, .y = self.translation.y + turned.y };
    }

    /// A world point into this transform's local space: `apply` undone. A zero scale has no inverse.
    pub fn applyInverse(self: Transform2D, world: Vec2f) Vec2f {
        const turned_back = rotate(.{ .x = world.x - self.translation.x, .y = world.y - self.translation.y }, -self.rotation);
        return .{ .x = turned_back.x / self.scale.x, .y = turned_back.y / self.scale.y };
    }

    /// The unit quad's corners — `(±0.5, ±0.5)` — under this transform, anticlockwise from the bottom
    /// left: where a quad drawn with it lands, and what an outline of it goes through.
    pub fn corners(self: Transform2D) [4]Vec2f {
        const signs = [4]Vec2f{ .{ .x = -0.5, .y = -0.5 }, .{ .x = 0.5, .y = -0.5 }, .{ .x = 0.5, .y = 0.5 }, .{ .x = -0.5, .y = 0.5 } };
        var result: [4]Vec2f = undefined;
        for (&result, signs) |*corner, local| corner.* = self.apply(local);
        return result;
    }

    /// The axis-aligned box around the unit quad under this transform, tight whether it is turned,
    /// stretched or flipped: the half-extents are the absolute linear part applied to `(0.5, 0.5)`.
    /// What a renderer culls against — `SpritePass.quadBounds` was this, privately.
    pub fn bounds(self: Transform2D) AABB2f {
        const cos_abs = @abs(@cos(self.rotation));
        const sin_abs = @abs(@sin(self.rotation));
        const scale_x = @abs(self.scale.x);
        const scale_y = @abs(self.scale.y);
        const half_x = (cos_abs * scale_x + sin_abs * scale_y) * 0.5;
        const half_y = (sin_abs * scale_x + cos_abs * scale_y) * 0.5;
        return .{
            .min = .{ .x = self.translation.x - half_x, .y = self.translation.y - half_y },
            .max = .{ .x = self.translation.x + half_x, .y = self.translation.y + half_y },
        };
    }

    /// Whether `point` is on the unit quad under this transform — where a quad drawn with it covers.
    /// Exact for a turned quad, not its bounding box; a quad with no area contains nothing.
    pub fn contains(self: Transform2D, point: Vec2f) bool {
        // Turned back, then measured against the half-extents rather than divided by the scale: a
        // negative scale (a flip) covers the same area as a positive one, and a zero one nothing.
        const local = rotate(.{ .x = point.x - self.translation.x, .y = point.y - self.translation.y }, -self.rotation);
        return @abs(local.x) <= @abs(self.scale.x) * 0.5 and @abs(local.y) <= @abs(self.scale.y) * 0.5 and
            self.scale.x != 0 and self.scale.y != 0;
    }

    pub fn inverseMat4(self: Transform2D) Mat4f {
        const c = @cos(self.rotation);
        const s = @sin(self.rotation);
        const inv_scale_x = 1.0 / self.scale.x;
        const inv_scale_y = 1.0 / self.scale.y;

        return .{
            .{ c * inv_scale_x, -s * inv_scale_y, 0.0, 0.0 },
            .{ s * inv_scale_x, c * inv_scale_y, 0.0, 0.0 },
            .{ 0.0, 0.0, 1.0, 0.0 },
            .{
                -(self.translation.x * c + self.translation.y * s) * inv_scale_x,
                (self.translation.x * s - self.translation.y * c) * inv_scale_y,
                -self.translation.z,
                1.0,
            },
        };
    }
};

test "a quarter turn is anticlockwise and exact to rounding" {
    const turned = rotate(.{ .x = 2, .y = 1 }, std.math.pi / 2.0);
    try std.testing.expectApproxEqAbs(@as(f32, -1), turned.x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 2), turned.y, 1e-6);
    // A full turn comes back, a half turn points the other way.
    const half = rotate(.{ .x = 2, .y = 1 }, std.math.pi);
    try std.testing.expectApproxEqAbs(@as(f32, -2), half.x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, -1), half.y, 1e-6);
}

test "apply then applyInverse is the identity, flipped and stretched too" {
    const transforms = [_]Transform2D{
        .{ .translation = .{ .x = 3, .y = -2, .z = 0.5 }, .scale = .{ .x = 2, .y = 0.5 }, .rotation = 0.7 },
        .{ .translation = .{ .x = -1, .y = 4, .z = 0 }, .scale = .{ .x = -1.5, .y = 3 }, .rotation = -2.1 },
        .{ .translation = .{ .x = 0, .y = 0, .z = 0 }, .scale = .{ .x = -1, .y = -1 }, .rotation = std.math.pi / 3.0 },
    };
    const points = [_]Vec2f{ .{ .x = 0, .y = 0 }, .{ .x = 0.5, .y = -0.5 }, .{ .x = -3, .y = 7.25 } };
    for (transforms) |transform| {
        const m = transform.mat4();
        for (points) |local| {
            const world = transform.apply(local);
            // Where the matrix the shader uses puts it, so `apply` is not merely self-consistent.
            try std.testing.expectApproxEqAbs(m[0][0] * local.x + m[1][0] * local.y + m[3][0], world.x, 1e-5);
            try std.testing.expectApproxEqAbs(m[0][1] * local.x + m[1][1] * local.y + m[3][1], world.y, 1e-5);
            const back = transform.applyInverse(world);
            try std.testing.expectApproxEqAbs(local.x, back.x, 1e-5);
            try std.testing.expectApproxEqAbs(local.y, back.y, 1e-5);
        }
    }
}

test "a turned quad's bounds contain its corners" {
    const transform = Transform2D{
        .translation = .{ .x = 3.0, .y = -2.0, .z = 0.0 },
        .scale = .{ .x = 2.0, .y = 0.5 },
        .rotation = 0.7,
    };
    const box = transform.bounds();
    const matrix = transform.mat4();

    // The same ±0.5 corners `batch.vert` generates, through the matrix it uses. Bounds failing to
    // contain one of these would cull a quad that is partly on screen — the one direction culling is
    // not allowed to be wrong in.
    for ([_]Vec3f{
        .{ .x = -0.5, .y = -0.5, .z = 0.0 },
        .{ .x = 0.5, .y = -0.5, .z = 0.0 },
        .{ .x = 0.5, .y = 0.5, .z = 0.0 },
        .{ .x = -0.5, .y = 0.5, .z = 0.0 },
    }) |corner| {
        const world = Matrix.mulVecAffine(matrix, corner);
        try std.testing.expect(world.x >= box.min.x - 1e-5);
        try std.testing.expect(world.x <= box.max.x + 1e-5);
        try std.testing.expect(world.y >= box.min.y - 1e-5);
        try std.testing.expect(world.y <= box.max.y + 1e-5);
    }
}

test "a quad's bounds are the tight box around its corners" {
    // Tightness is what the containment test above cannot see: it is one-sided, so bounds of ±1e9
    // would satisfy it. Turned *and* stretched unevenly, and flipped, because a square is where a
    // wrong formula is most likely to look right.
    for ([_]Transform2D{
        .{ .translation = .{ .x = 3.0, .y = -2.0, .z = 0.0 }, .scale = .{ .x = 2.0, .y = 0.5 }, .rotation = std.math.pi / 6.0 },
        .{ .translation = .{ .x = -1.0, .y = 1.0, .z = 0.0 }, .scale = .{ .x = -2.0, .y = 0.5 }, .rotation = 2.0 },
    }) |transform| {
        const box = transform.bounds();
        const matrix = transform.mat4();
        var expected = AABB2f.empty;
        for ([_]Vec3f{
            .{ .x = -0.5, .y = -0.5, .z = 0.0 },
            .{ .x = 0.5, .y = -0.5, .z = 0.0 },
            .{ .x = 0.5, .y = 0.5, .z = 0.0 },
            .{ .x = -0.5, .y = 0.5, .z = 0.0 },
        }) |corner| {
            const world = Matrix.mulVecAffine(matrix, corner);
            expected = expected.extend(.{ .x = world.x, .y = world.y });
        }
        // Equality, not containment: the formula is the exact box of the transformed rect, so any
        // slack is a bug rather than conservatism.
        const tolerance = 1e-5;
        try std.testing.expectApproxEqAbs(expected.min.x, box.min.x, tolerance);
        try std.testing.expectApproxEqAbs(expected.min.y, box.min.y, tolerance);
        try std.testing.expectApproxEqAbs(expected.max.x, box.max.x, tolerance);
        try std.testing.expectApproxEqAbs(expected.max.y, box.max.y, tolerance);
    }
}

test "a transform's corners are where its matrix puts the unit quad's" {
    const transform = Transform2D{
        .translation = .{ .x = 1, .y = -2, .z = 0.5 },
        .scale = .{ .x = 2, .y = -0.5 },
        .rotation = 0.6,
    };
    // Through the matrix the shader uses, not the same arithmetic again: the outline must agree with
    // what is drawn.
    const m = transform.mat4();
    const unit = [4][2]f32{ .{ -0.5, -0.5 }, .{ 0.5, -0.5 }, .{ 0.5, 0.5 }, .{ -0.5, 0.5 } };
    for (transform.corners(), unit) |corner, local| {
        try std.testing.expectApproxEqAbs(m[0][0] * local[0] + m[1][0] * local[1] + m[3][0], corner.x, 1e-5);
        try std.testing.expectApproxEqAbs(m[0][1] * local[0] + m[1][1] * local[1] + m[3][1], corner.y, 1e-5);
    }
}

test "a turned quad contains its own area, not its bounding box's corners" {
    // A unit square turned 45° is the diamond |x| + |y| <= 0.707: (0.6, 0.3) is inside its bounding
    // box (half-width 0.707) and outside the diamond; (0.3, 0.3) is inside both.
    const diamond = Transform2D{ .translation = .{ .x = 0, .y = 0, .z = 0 }, .rotation = std.math.pi / 4.0, .scale = .{ .x = 1, .y = 1 } };
    try std.testing.expect(diamond.contains(.{ .x = 0.3, .y = 0.3 }));
    try std.testing.expect(!diamond.contains(.{ .x = 0.6, .y = 0.3 }));
    // Flipped, it covers the same place.
    const flipped = Transform2D{ .translation = .{ .x = 2, .y = 0, .z = 0 }, .rotation = 0, .scale = .{ .x = -2, .y = 1 } };
    try std.testing.expect(flipped.contains(.{ .x = 2.9, .y = 0.4 }));
    try std.testing.expect(!flipped.contains(.{ .x = 3.1, .y = 0 }));
}

test "Transform2D inverseMat4" {
    const transform = Transform2D{
        .translation = .{ .x = 10.0, .y = 20.0, .z = 30.0 },
        .scale = .{ .x = 2.0, .y = 4.0 },
        .rotation = 0.25,
    };

    const result = Matrix.mulMat(transform.mat4(), transform.inverseMat4());
    const expected = Matrix.identity(4, f32);

    inline for (0..4) |col| {
        inline for (0..4) |row| {
            try std.testing.expectApproxEqAbs(expected[col][row], result[col][row], std.math.floatEps(f32));
        }
    }
}

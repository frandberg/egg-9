const Vector = @import("vector.zig");
const Matrix = @import("matrix.zig");
const Geometry = @import("geometry.zig");
const std = @import("std");

const Vec = Vector.Vec;

const Vec2f = Vec(2, f32);
const Vec3f = Vec(3, f32);
const Mat4f = Matrix.Mat(4, 4, f32);
const AABB2f = Geometry.AABB2(f32);

/// `v` turned counterclockwise by `angle` radians about the origin.
///
/// **The one place a 2D turn is written.** Everything that turns a point goes through it, so no two
/// turns disagree in the last bit or in the sign that decides which way they go.
pub fn rotate(v: Vec2f, angle: f32) Vec2f {
    const c = @cos(angle);
    const s = @sin(angle);
    return .{ .x = v.x * c - v.y * s, .y = v.x * s + v.y * c };
}

/// One axis's scale `t` of the way from `from` to `to`, or `to`'s once `t` is past 0 when the sign
/// changes: a flip is no motion, and a blend through zero would draw the thing flat.
pub fn lerpScale(from: f32, to: f32, t: f32) f32 {
    if ((from < 0) != (to < 0)) return if (t > 0) to else from;
    return from + (to - from) * t;
}

/// A 2D placement: scaled, then turned counterclockwise by `rotation` radians, then moved to `position`,
/// whose `z` is depth — farther is larger. Places the unit quad, corners at `(±0.5, ±0.5)`, that
/// sprites and other quads are drawn from, and an entity: its `transform` component, relative to its
/// parent, and where that puts it in the world (`scene.Hierarchy.world`). What a value is relative to
/// is said by whoever holds it.
pub const Transform2D = struct {
    position: Vec3f,
    /// Radians, counterclockwise.
    rotation: f32 = 0,
    /// Per axis, in its own frame; negative flips.
    scale: Vec2f = .{ .x = 1, .y = 1 },

    pub const identity = Transform2D{ .position = .{ .x = 0.0, .y = 0.0, .z = 0.0 } };

    /// Its position without depth.
    pub fn xy(self: Transform2D) Vec2f {
        return .{ .x = self.position.x, .y = self.position.y };
    }

    /// This placement as a column-major 4×4 matrix — the one a shader places the unit quad with.
    pub fn mat4(self: Transform2D) Mat4f {
        const c = @cos(self.rotation);
        const s = @sin(self.rotation);

        return .{
            .{ c * self.scale.x, s * self.scale.x, 0.0, 0.0 },
            .{ -s * self.scale.y, c * self.scale.y, 0.0, 0.0 },
            .{ 0.0, 0.0, 1.0, 0.0 },
            .{ self.position.x, self.position.y, self.position.z, 1.0 },
        };
    }

    /// A point in this transform's local space into the world: scaled, then turned, then moved — what
    /// `mat4` does to a point, without the z. The unit quad's corners are local `(±0.5, ±0.5)`.
    pub fn apply(self: Transform2D, local: Vec2f) Vec2f {
        const turned = rotate(.{ .x = local.x * self.scale.x, .y = local.y * self.scale.y }, self.rotation);
        return .{ .x = self.position.x + turned.x, .y = self.position.y + turned.y };
    }

    /// A world point into this transform's local space: `apply` undone. A zero scale has no inverse.
    pub fn applyInverse(self: Transform2D, world: Vec2f) Vec2f {
        const turned_back = rotate(.{ .x = world.x - self.position.x, .y = world.y - self.position.y }, -self.rotation);
        return .{ .x = turned_back.x / self.scale.x, .y = turned_back.y / self.scale.y };
    }

    /// `local` placed in this transform's space: what a child's transform is in the world, its parent's
    /// being this one. A point through the result lands where it lands through `local` then `self`,
    /// and depth adds, so a child keeps its depth relative to its parent.
    ///
    /// **Exact whenever the result has no skew** — a parent scaled the same on both axes, or a child
    /// turned by a multiple of a quarter turn — and a stretched parent turning a child by anything else
    /// would skew it, which a `Transform2D` cannot hold (nor a quad, which is one). The skew is dropped:
    /// the child keeps its turn, and each axis keeps the length the parent gives it along that turn.
    ///
    /// **Turns add**, not recovered from the result's axes, so a child turned past a full circle stays
    /// turned that far; under a mirrored parent (one axis negative) the child's turn runs the other
    /// way, as a mirror does.
    pub fn compose(self: Transform2D, local: Transform2D) Transform2D {
        const rotation = if (self.isMirrored()) self.rotation - local.rotation else self.rotation + local.rotation;
        // The child's axes, scaled, through the parent's linear part, read back in the result's turn.
        const x_axis = rotate(self.applyLinear(rotate(.{ .x = local.scale.x, .y = 0 }, local.rotation)), -rotation);
        const y_axis = rotate(self.applyLinear(rotate(.{ .x = 0, .y = local.scale.y }, local.rotation)), -rotation);
        const position = self.apply(.{ .x = local.position.x, .y = local.position.y });
        return .{
            .position = .{ .x = position.x, .y = position.y, .z = self.position.z + local.position.z },
            .rotation = rotation,
            .scale = .{ .x = x_axis.x, .y = y_axis.y },
        };
    }

    /// `world` in this transform's space: `compose` undone, so `self.compose(self.localize(world))` is
    /// `world` wherever `compose` is exact. What a child's transform must be to stay at `world` under
    /// this parent. A zero scale has no inverse.
    pub fn localize(self: Transform2D, world: Transform2D) Transform2D {
        const rotation = if (self.isMirrored()) self.rotation - world.rotation else world.rotation - self.rotation;
        const x_axis = rotate(self.applyLinearInverse(rotate(.{ .x = world.scale.x, .y = 0 }, world.rotation)), -rotation);
        const y_axis = rotate(self.applyLinearInverse(rotate(.{ .x = 0, .y = world.scale.y }, world.rotation)), -rotation);
        const position = self.applyInverse(.{ .x = world.position.x, .y = world.position.y });
        return .{
            .position = .{ .x = position.x, .y = position.y, .z = world.position.z - self.position.z },
            .rotation = rotation,
            .scale = .{ .x = x_axis.x, .y = y_axis.y },
        };
    }

    /// Whether this transform mirrors what it places: one axis negative, not both, which is a half turn.
    fn isMirrored(self: Transform2D) bool {
        return (self.scale.x < 0) != (self.scale.y < 0);
    }

    /// A direction through this transform: scaled, then turned — `apply` without the move.
    fn applyLinear(self: Transform2D, v: Vec2f) Vec2f {
        return rotate(.{ .x = v.x * self.scale.x, .y = v.y * self.scale.y }, self.rotation);
    }

    fn applyLinearInverse(self: Transform2D, v: Vec2f) Vec2f {
        const turned_back = rotate(v, -self.rotation);
        return .{ .x = turned_back.x / self.scale.x, .y = turned_back.y / self.scale.y };
    }

    /// The unit quad's corners — `(±0.5, ±0.5)` — under this transform, counterclockwise from the bottom
    /// left: where a quad drawn with it lands, and what an outline of it goes through.
    pub fn corners(self: Transform2D) [4]Vec2f {
        const signs = [4]Vec2f{ .{ .x = -0.5, .y = -0.5 }, .{ .x = 0.5, .y = -0.5 }, .{ .x = 0.5, .y = 0.5 }, .{ .x = -0.5, .y = 0.5 } };
        var result: [4]Vec2f = undefined;
        for (&result, signs) |*corner, local| corner.* = self.apply(local);
        return result;
    }

    /// The axis-aligned box around the unit quad under this transform, tight whether it is turned,
    /// stretched or flipped: the half-extents are the absolute linear part applied to `(0.5, 0.5)`.
    /// What a renderer culls against.
    pub fn bounds(self: Transform2D) AABB2f {
        const cos_abs = @abs(@cos(self.rotation));
        const sin_abs = @abs(@sin(self.rotation));
        const scale_x = @abs(self.scale.x);
        const scale_y = @abs(self.scale.y);
        const half_x = (cos_abs * scale_x + sin_abs * scale_y) * 0.5;
        const half_y = (sin_abs * scale_x + cos_abs * scale_y) * 0.5;
        return .{
            .min = .{ .x = self.position.x - half_x, .y = self.position.y - half_y },
            .max = .{ .x = self.position.x + half_x, .y = self.position.y + half_y },
        };
    }

    /// Whether `point` is on the unit quad under this transform — where a quad drawn with it covers.
    /// Exact for a turned quad, not its bounding box; a quad with no area contains nothing.
    pub fn contains(self: Transform2D, point: Vec2f) bool {
        // Turned back, then measured against the half-extents rather than divided by the scale: a
        // negative scale (a flip) covers the same area as a positive one, and a zero one nothing.
        const local = rotate(.{ .x = point.x - self.position.x, .y = point.y - self.position.y }, -self.rotation);
        return @abs(local.x) <= @abs(self.scale.x) * 0.5 and @abs(local.y) <= @abs(self.scale.y) * 0.5 and
            self.scale.x != 0 and self.scale.y != 0;
    }

    /// The transform whose `mat4` is `matrix`: its translation, the turn of its x axis, and each axis's
    /// length as the scale — `mat4` undone, for a matrix of a turn, a scale per axis and a move, as
    /// every `mat4` is. A mirror comes back on y: a matrix mirrored on x is the same placement as one
    /// turned half a circle and mirrored on y. A shear is not kept.
    pub fn fromMat4(matrix: Mat4f) Transform2D {
        const x_axis: Vec2f = .{ .x = matrix[0][0], .y = matrix[0][1] };
        const y_axis: Vec2f = .{ .x = matrix[1][0], .y = matrix[1][1] };
        const determinant = x_axis.x * y_axis.y - x_axis.y * y_axis.x;
        const length_y = @sqrt(y_axis.x * y_axis.x + y_axis.y * y_axis.y);
        return .{
            .position = .{ .x = matrix[3][0], .y = matrix[3][1], .z = matrix[3][2] },
            .rotation = std.math.atan2(x_axis.y, x_axis.x),
            .scale = .{ .x = @sqrt(x_axis.x * x_axis.x + x_axis.y * x_axis.y), .y = if (determinant < 0) -length_y else length_y },
        };
    }

    /// The placement `t` of the way from `from` to `to`: `from` at 0, `to` at 1. The position and the
    /// scale are blended straight, the turn the shorter way round, and an axis whose scale changes
    /// sign — a flip, which is no motion — takes `to`'s at once.
    pub fn lerp(from: Transform2D, to: Transform2D, t: f32) Transform2D {
        var turn = to.rotation - from.rotation;
        turn -= std.math.tau * @round(turn / std.math.tau);
        return .{
            .position = Vector.lerp(from.position, to.position, t),
            .rotation = from.rotation + turn * t,
            .scale = .{ .x = lerpScale(from.scale.x, to.scale.x, t), .y = lerpScale(from.scale.y, to.scale.y, t) },
        };
    }

    /// `mat4` inverted. A zero scale has no inverse.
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
                -(self.position.x * c + self.position.y * s) * inv_scale_x,
                (self.position.x * s - self.position.y * c) * inv_scale_y,
                -self.position.z,
                1.0,
            },
        };
    }
};

test "a quarter turn is counterclockwise and exact to rounding" {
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
        .{ .position = .{ .x = 3, .y = -2, .z = 0.5 }, .scale = .{ .x = 2, .y = 0.5 }, .rotation = 0.7 },
        .{ .position = .{ .x = -1, .y = 4, .z = 0 }, .scale = .{ .x = -1.5, .y = 3 }, .rotation = -2.1 },
        .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .scale = .{ .x = -1, .y = -1 }, .rotation = std.math.pi / 3.0 },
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

/// Where `point` lands through each transform in turn, innermost first: the composition's meaning,
/// written without `compose`.
fn applyEach(transforms: []const Transform2D, point: Vec2f) Vec2f {
    var p = point;
    var i = transforms.len;
    while (i > 0) {
        i -= 1;
        p = transforms[i].apply(p);
    }
    return p;
}

fn expectSamePlacement(expected: Transform2D, actual: Transform2D) !void {
    const tolerance = 1e-4;
    try std.testing.expectApproxEqAbs(expected.position.x, actual.position.x, tolerance);
    try std.testing.expectApproxEqAbs(expected.position.y, actual.position.y, tolerance);
    try std.testing.expectApproxEqAbs(expected.position.z, actual.position.z, tolerance);
    try std.testing.expectApproxEqAbs(expected.rotation, actual.rotation, tolerance);
    try std.testing.expectApproxEqAbs(expected.scale.x, actual.scale.x, tolerance);
    try std.testing.expectApproxEqAbs(expected.scale.y, actual.scale.y, tolerance);
}

test "a composed transform puts a point where the child then the parent put it" {
    // Each pair has no skew to lose: a uniform parent, a mirrored one, and a stretched parent with a
    // child turned a quarter — where the child's width lies along the parent's height and must take
    // its stretch, which multiplying the scales per axis gets wrong.
    const pairs = [_][2]Transform2D{
        .{
            .{ .position = .{ .x = 3, .y = -2, .z = 0.5 }, .scale = .{ .x = 2, .y = 2 }, .rotation = 0.7 },
            .{ .position = .{ .x = 1, .y = 0.5, .z = 0.25 }, .scale = .{ .x = 0.5, .y = 3 }, .rotation = -1.1 },
        },
        .{
            .{ .position = .{ .x = -1, .y = 4, .z = 0 }, .scale = .{ .x = -1.5, .y = 1.5 }, .rotation = 0.4 },
            .{ .position = .{ .x = 2, .y = -1, .z = 0.1 }, .scale = .{ .x = 1, .y = -2 }, .rotation = 2.3 },
        },
        .{
            .{ .position = .{ .x = 0, .y = 1, .z = 0 }, .scale = .{ .x = 2, .y = 0.5 }, .rotation = 0.3 },
            .{ .position = .{ .x = 1, .y = 1, .z = 0 }, .scale = .{ .x = 1, .y = 3 }, .rotation = std.math.pi / 2.0 },
        },
    };
    const points = [_]Vec2f{ .{ .x = 0, .y = 0 }, .{ .x = 0.5, .y = -0.5 }, .{ .x = -3, .y = 7.25 } };
    for (pairs) |pair| {
        const composed = pair[0].compose(pair[1]);
        for (points) |point| {
            const expected = applyEach(&pair, point);
            const actual = composed.apply(point);
            try std.testing.expectApproxEqAbs(expected.x, actual.x, 1e-4);
            try std.testing.expectApproxEqAbs(expected.y, actual.y, 1e-4);
        }
        // Depth adds.
        try std.testing.expectApproxEqAbs(pair[0].position.z + pair[1].position.z, composed.position.z, 1e-6);
    }
}

test "composition nests: three levels place a point as each does in turn" {
    const chain = [_]Transform2D{
        .{ .position = .{ .x = 5, .y = 0, .z = 1 }, .scale = .{ .x = -2, .y = 2 }, .rotation = 0.5 },
        .{ .position = .{ .x = 0, .y = 2, .z = -0.5 }, .scale = .{ .x = 0.5, .y = 0.5 }, .rotation = -1.2 },
        .{ .position = .{ .x = 1, .y = 0, .z = 0.25 }, .scale = .{ .x = 1, .y = -1 }, .rotation = 3.0 },
    };
    const composed = chain[0].compose(chain[1]).compose(chain[2]);
    const point = Vec2f{ .x = 0.5, .y = 0.5 };
    const expected = applyEach(&chain, point);
    try std.testing.expectApproxEqAbs(expected.x, composed.apply(point).x, 1e-4);
    try std.testing.expectApproxEqAbs(expected.y, composed.apply(point).y, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 0.75), composed.position.z, 1e-6);
}

test "a turn past a full circle survives composing, and runs the other way under a mirror" {
    const parent = Transform2D{ .position = .{ .x = 0, .y = 0, .z = 0 }, .scale = .{ .x = 1, .y = 1 }, .rotation = 0.5 };
    const local = Transform2D{ .position = .{ .x = 0, .y = 0, .z = 0 }, .scale = .{ .x = 1, .y = 1 }, .rotation = 7.0 };
    try std.testing.expectApproxEqAbs(@as(f32, 7.5), parent.compose(local).rotation, 1e-6);
    var mirror = parent;
    mirror.scale.x = -1;
    try std.testing.expectApproxEqAbs(@as(f32, -6.5), mirror.compose(local).rotation, 1e-6);
}

test "localize undoes compose, and compose undoes localize" {
    const parents = [_]Transform2D{
        .{ .position = .{ .x = 3, .y = -2, .z = 0.5 }, .scale = .{ .x = 2, .y = 2 }, .rotation = 0.7 },
        .{ .position = .{ .x = -1, .y = 4, .z = 0 }, .scale = .{ .x = -1.5, .y = 1.5 }, .rotation = 0.4 },
        .{ .position = .{ .x = 0, .y = 1, .z = 0.2 }, .scale = .{ .x = 2, .y = 0.5 }, .rotation = 0.3 },
    };
    const local = Transform2D{ .position = .{ .x = 1, .y = 1, .z = 0.1 }, .scale = .{ .x = 1, .y = -3 }, .rotation = std.math.pi / 2.0 };
    for (parents) |parent| {
        try expectSamePlacement(local, parent.localize(parent.compose(local)));
        const world = parent.compose(local);
        try expectSamePlacement(world, parent.compose(parent.localize(world)));
    }
}

test "a turned quad's bounds contain its corners" {
    const transform = Transform2D{
        .position = .{ .x = 3.0, .y = -2.0, .z = 0.0 },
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
        .{ .position = .{ .x = 3.0, .y = -2.0, .z = 0.0 }, .scale = .{ .x = 2.0, .y = 0.5 }, .rotation = std.math.pi / 6.0 },
        .{ .position = .{ .x = -1.0, .y = 1.0, .z = 0.0 }, .scale = .{ .x = -2.0, .y = 0.5 }, .rotation = 2.0 },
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
        .position = .{ .x = 1, .y = -2, .z = 0.5 },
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
    const diamond = Transform2D{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = std.math.pi / 4.0, .scale = .{ .x = 1, .y = 1 } };
    try std.testing.expect(diamond.contains(.{ .x = 0.3, .y = 0.3 }));
    try std.testing.expect(!diamond.contains(.{ .x = 0.6, .y = 0.3 }));
    // Flipped, it covers the same place.
    const flipped = Transform2D{ .position = .{ .x = 2, .y = 0, .z = 0 }, .rotation = 0, .scale = .{ .x = -2, .y = 1 } };
    try std.testing.expect(flipped.contains(.{ .x = 2.9, .y = 0.4 }));
    try std.testing.expect(!flipped.contains(.{ .x = 3.1, .y = 0 }));
}

test "fromMat4 gives back a transform whose matrix is the one it was given, mirrored either way" {
    const cases = [_]Transform2D{
        .{ .position = .{ .x = 3, .y = -2, .z = 0.4 }, .rotation = 0.5, .scale = .{ .x = 2, .y = 3 } },
        .{ .position = .{ .x = 0, .y = 1, .z = 0 }, .rotation = -2.5, .scale = .{ .x = -1.5, .y = 0.5 } },
        .{ .position = .{ .x = 7, .y = 7, .z = 0.9 }, .rotation = 1, .scale = .{ .x = 4, .y = -2 } },
    };
    for (cases) |transform| {
        const matrix = transform.mat4();
        const back = Transform2D.fromMat4(matrix).mat4();
        for (matrix, back) |want, got| inline for (0..4) |row| try std.testing.expectApproxEqAbs(want[row], got[row], 1e-5);
    }
    // An unmirrored one keeps its own turn and scale, not merely an equal matrix.
    const plain = Transform2D.fromMat4(cases[0].mat4());
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), plain.rotation, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 3), plain.scale.y, 1e-6);
}

test "Transform2D inverseMat4" {
    const transform = Transform2D{
        .position = .{ .x = 10.0, .y = 20.0, .z = 30.0 },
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

fn expectSamePlacement2D(expected: Transform2D, actual: Transform2D) !void {
    const e = expected.mat4();
    const a = actual.mat4();
    inline for (0..4) |column| inline for (0..4) |row| {
        try std.testing.expectApproxEqAbs(e[column][row], a[column][row], 1e-5);
    };
}

test "lerp is each end at 0 and 1, and between them halfway at 0.5" {
    const from: Transform2D = .{ .position = .{ .x = 1, .y = -2, .z = 0.5 }, .rotation = 0.25, .scale = .{ .x = 2, .y = 1 } };
    const to: Transform2D = .{ .position = .{ .x = 5, .y = 2, .z = 1.5 }, .rotation = 1.25, .scale = .{ .x = 4, .y = 3 } };
    try expectSamePlacement2D(from, Transform2D.lerp(from, to, 0));
    try expectSamePlacement2D(to, Transform2D.lerp(from, to, 1));
    try expectSamePlacement2D(.{ .position = .{ .x = 3, .y = 0, .z = 1 }, .rotation = 0.75, .scale = .{ .x = 3, .y = 2 } }, Transform2D.lerp(from, to, 0.5));
}

test "lerp turns the shorter way round, across a half turn" {
    // From just short of a half turn to just past it the other way: 0.2 radians apart, not 2π − 0.2.
    const from: Transform2D = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = std.math.pi - 0.1 };
    const to: Transform2D = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = -std.math.pi + 0.1 };
    try expectSamePlacement2D(.{ .position = from.position, .rotation = std.math.pi }, Transform2D.lerp(from, to, 0.5));
    try expectSamePlacement2D(to, Transform2D.lerp(from, to, 1));
}

test "lerp takes a flipped axis's scale at once, and blends the other" {
    const from: Transform2D = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .scale = .{ .x = 1, .y = 1 } };
    const to: Transform2D = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .scale = .{ .x = -1, .y = 3 } };
    const early = Transform2D.lerp(from, to, 0.1);
    try std.testing.expectEqual(@as(f32, -1), early.scale.x);
    try std.testing.expectApproxEqAbs(@as(f32, 1.2), early.scale.y, 1e-6);
    try std.testing.expectEqual(@as(f32, 1), Transform2D.lerp(from, to, 0).scale.x);
}

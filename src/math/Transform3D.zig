//! A 3D placement: scaled, then turned by `rotation`, then moved to `position` — in egg-9's
//! left-handed space, +x right, +y up, +z forward. What a 3D entity's `transform` component is,
//! relative to its parent, and where that puts it in the world. A placement turned only about +z
//! places as the same `Transform2D` does (`fromTransform2D`).

const std = @import("std");
const Vector = @import("vector.zig");
const Matrix = @import("matrix.zig");
const Quat = @import("Quat.zig");
const Transform2D = @import("transform.zig").Transform2D;
const lerpScale = @import("transform.zig").lerpScale;

const Vec3f = Vector.Vec3(f32);
const Mat4f = Matrix.Mat(4, 4, f32);

const Transform3D = @This();

position: Vec3f,
/// A unit quaternion.
rotation: Quat = .identity,
/// Per axis, in its own frame; negative mirrors.
scale: Vec3f = .{ .x = 1, .y = 1, .z = 1 },

pub const identity: Transform3D = .{ .position = .{ .x = 0, .y = 0, .z = 0 } };

/// A 2D placement as the 3D one that places the same: turned about +z, its scale along z 1.
pub fn fromTransform2D(flat: Transform2D) Transform3D {
    return .{
        .position = flat.position,
        .rotation = .fromAxisAngle(.{ .x = 0, .y = 0, .z = 1 }, flat.rotation),
        .scale = .{ .x = flat.scale.x, .y = flat.scale.y, .z = 1 },
    };
}

/// This placement as a column-major 4×4 matrix: each column an axis, turned and scaled, then the
/// position.
pub fn mat4(self: Transform3D) Mat4f {
    const x = Vector.mulScalar(self.rotation.rotate(.{ .x = 1, .y = 0, .z = 0 }), self.scale.x);
    const y = Vector.mulScalar(self.rotation.rotate(.{ .x = 0, .y = 1, .z = 0 }), self.scale.y);
    const z = Vector.mulScalar(self.rotation.rotate(.{ .x = 0, .y = 0, .z = 1 }), self.scale.z);
    return .{
        .{ x.x, x.y, x.z, 0 },
        .{ y.x, y.y, y.z, 0 },
        .{ z.x, z.y, z.z, 0 },
        .{ self.position.x, self.position.y, self.position.z, 1 },
    };
}

/// The inverse of `mat4`: world space into this placement's. A zero scale has no inverse.
pub fn inverseMat4(self: Transform3D) Mat4f {
    const back = self.rotation.conjugate();
    // Each row of the inverse's linear part is an axis turned and divided by its scale.
    const x = Vector.mulScalar(self.rotation.rotate(.{ .x = 1, .y = 0, .z = 0 }), 1 / self.scale.x);
    const y = Vector.mulScalar(self.rotation.rotate(.{ .x = 0, .y = 1, .z = 0 }), 1 / self.scale.y);
    const z = Vector.mulScalar(self.rotation.rotate(.{ .x = 0, .y = 0, .z = 1 }), 1 / self.scale.z);
    const moved = back.rotate(Vector.mulScalar(self.position, -1));
    return .{
        .{ x.x, y.x, z.x, 0 },
        .{ x.y, y.y, z.y, 0 },
        .{ x.z, y.z, z.z, 0 },
        .{ moved.x / self.scale.x, moved.y / self.scale.y, moved.z / self.scale.z, 1 },
    };
}

/// A point in this placement's space into the world: scaled, turned, moved — what `mat4` does to it.
pub fn apply(self: Transform3D, local: Vec3f) Vec3f {
    return Vector.add(self.position, self.applyLinear(local));
}

/// A world point into this placement's space: `apply` undone. A zero scale has no inverse.
pub fn applyInverse(self: Transform3D, world: Vec3f) Vec3f {
    return self.applyLinearInverse(Vector.sub(world, self.position));
}

/// Where +x points, turned: the placement's right, unit length whatever its scale.
pub fn right(self: Transform3D) Vec3f {
    return self.rotation.rotate(.{ .x = 1, .y = 0, .z = 0 });
}

/// Where +y points, turned: the placement's up.
pub fn up(self: Transform3D) Vec3f {
    return self.rotation.rotate(.{ .x = 0, .y = 1, .z = 0 });
}

/// Where +z points, turned: the placement's forward.
pub fn forward(self: Transform3D) Vec3f {
    return self.rotation.rotate(.{ .x = 0, .y = 0, .z = 1 });
}

/// `local` placed in this placement's space: what a child's transform is in the world, its parent's
/// being this one. A point through the result lands where it lands through `local` then `self`.
///
/// **Exact whenever the result has no skew** — a parent scaled the same on every axis, or a child turned
/// only by quarter turns about the parent's axes — as `Transform2D.compose` is, and for the same reason:
/// otherwise the skew is dropped, the child keeping its turn and each axis the length the parent gives
/// it along that turn. Under a mirroring parent (an odd number of negative axes) the child's turn runs
/// the other way, as a mirror's does.
pub fn compose(self: Transform3D, local: Transform3D) Transform3D {
    const rotation = self.rotation.mul(mirror(local.rotation, self.scale)).normalize();
    var result: Transform3D = .{ .position = self.apply(local.position), .rotation = rotation };
    inline for (.{ "x", "y", "z" }) |axis| {
        // The child's axis, scaled, through the parent's linear part, read back in the result's turn.
        var unit: Vec3f = .{ .x = 0, .y = 0, .z = 0 };
        @field(unit, axis) = @field(local.scale, axis);
        const placed = rotation.conjugate().rotate(self.applyLinear(local.rotation.rotate(unit)));
        @field(result.scale, axis) = @field(placed, axis);
    }
    return result;
}

/// `world` in this placement's space: `compose` undone, so `self.compose(self.localize(world))` is
/// `world` wherever `compose` is exact. What a child's transform must be to stay at `world` under this
/// parent. A zero scale has no inverse.
pub fn localize(self: Transform3D, world: Transform3D) Transform3D {
    const rotation = mirror(self.rotation.conjugate().mul(world.rotation), self.scale).normalize();
    var result: Transform3D = .{ .position = self.applyInverse(world.position), .rotation = rotation };
    inline for (.{ "x", "y", "z" }) |axis| {
        var unit: Vec3f = .{ .x = 0, .y = 0, .z = 0 };
        @field(unit, axis) = @field(world.scale, axis);
        const placed = rotation.conjugate().rotate(self.applyLinearInverse(world.rotation.rotate(unit)));
        @field(result.scale, axis) = @field(placed, axis);
    }
    return result;
}

/// The placement `t` of the way from `from` to `to`: `from` at 0, `to` at 1. The position and the
/// scale are blended straight, the turn along the shorter arc (`Quat.slerp`), and an axis whose scale
/// changes sign — a mirror, which is no motion — takes `to`'s at once.
pub fn lerp(from: Transform3D, to: Transform3D, t: f32) Transform3D {
    return .{
        .position = Vector.lerp(from.position, to.position, t),
        .rotation = Quat.slerp(from.rotation, to.rotation, t),
        .scale = .{
            .x = lerpScale(from.scale.x, to.scale.x, t),
            .y = lerpScale(from.scale.y, to.scale.y, t),
            .z = lerpScale(from.scale.z, to.scale.z, t),
        },
    };
}

/// `rotation` seen through the mirror `scale`'s signs make: the same turn, about the mirrored axis, and
/// the other way for an odd number of mirrors. Its own inverse.
fn mirror(rotation: Quat, scale: Vec3f) Quat {
    const sx: f32 = if (scale.x < 0) -1 else 1;
    const sy: f32 = if (scale.y < 0) -1 else 1;
    const sz: f32 = if (scale.z < 0) -1 else 1;
    const handedness = sx * sy * sz;
    return .{ .x = rotation.x * sx * handedness, .y = rotation.y * sy * handedness, .z = rotation.z * sz * handedness, .w = rotation.w };
}

/// A direction through this placement: scaled, then turned — `apply` without the move.
fn applyLinear(self: Transform3D, v: Vec3f) Vec3f {
    return self.rotation.rotate(.{ .x = v.x * self.scale.x, .y = v.y * self.scale.y, .z = v.z * self.scale.z });
}

fn applyLinearInverse(self: Transform3D, v: Vec3f) Vec3f {
    const back = self.rotation.conjugate().rotate(v);
    return .{ .x = back.x / self.scale.x, .y = back.y / self.scale.y, .z = back.z / self.scale.z };
}

const tolerance = 1e-4;

fn expectMat(expected: Mat4f, actual: Mat4f) !void {
    inline for (0..4) |column| inline for (0..4) |row| {
        try std.testing.expectApproxEqAbs(expected[column][row], actual[column][row], tolerance);
    };
}

fn expectSamePlacement(expected: Transform3D, actual: Transform3D) !void {
    try expectMat(expected.mat4(), actual.mat4());
}

const turned: Transform3D = .{
    .position = .{ .x = 1, .y = -2, .z = 3 },
    .rotation = .fromAxisAngle(.{ .x = 0.3, .y = 1, .z = -0.4 }, 0.9),
    .scale = .{ .x = 1.5, .y = 0.5, .z = 2 },
};

test "a placement turned about z places as the same 2D placement" {
    const flat: Transform2D = .{ .position = .{ .x = 4, .y = -1, .z = 0.25 }, .rotation = 1.2, .scale = .{ .x = -2, .y = 3 } };
    try expectMat(flat.mat4(), fromTransform2D(flat).mat4());
    // And so does what composing two of them makes, a mirroring parent included.
    const parent: Transform2D = .{ .position = .{ .x = 1, .y = 2, .z = 0.5 }, .rotation = 0.4, .scale = .{ .x = -1, .y = 1 } };
    try expectSamePlacement(fromTransform2D(parent.compose(flat)), fromTransform2D(parent).compose(fromTransform2D(flat)));
}

test "a point through apply lands where mat4 sends it, and applyInverse brings it back" {
    const local: Vec3f = .{ .x = 0.5, .y = -1.25, .z = 2 };
    const placed = turned.apply(local);
    const through = Matrix.mulVec(turned.mat4(), Vector.Vec4(f32){ .x = local.x, .y = local.y, .z = local.z, .w = 1 });
    try std.testing.expectApproxEqAbs(through.x, placed.x, tolerance);
    try std.testing.expectApproxEqAbs(through.y, placed.y, tolerance);
    try std.testing.expectApproxEqAbs(through.z, placed.z, tolerance);
    const back = turned.applyInverse(placed);
    try std.testing.expectApproxEqAbs(local.x, back.x, tolerance);
    try std.testing.expectApproxEqAbs(local.y, back.y, tolerance);
    try std.testing.expectApproxEqAbs(local.z, back.z, tolerance);
}

test "the inverse matrix undoes the placement" {
    try expectMat(Matrix.identity(4, f32), Matrix.mulMat(turned.inverseMat4(), turned.mat4()));
    try expectMat(Matrix.identity(4, f32), Matrix.mulMat(turned.mat4(), turned.inverseMat4()));
}

test "compose places a child as the product of the matrices under a parent scaled alike on every axis" {
    const parent: Transform3D = .{
        .position = .{ .x = -3, .y = 0.5, .z = 1 },
        .rotation = .fromAxisAngle(.{ .x = 1, .y = 0.2, .z = 0.7 }, -1.4),
        .scale = .{ .x = 2, .y = 2, .z = 2 },
    };
    try expectMat(Matrix.mulMat(parent.mat4(), turned.mat4()), parent.compose(turned).mat4());
    // Mirrored on one axis, the child turns the other way and still lands where the product puts it.
    const mirrored: Transform3D = .{ .position = parent.position, .rotation = parent.rotation, .scale = .{ .x = -2, .y = 2, .z = 2 } };
    try expectMat(Matrix.mulMat(mirrored.mat4(), turned.mat4()), mirrored.compose(turned).mat4());
}

test "localize undoes compose, and compose undoes localize" {
    const parent: Transform3D = .{
        .position = .{ .x = 2, .y = 1, .z = -1 },
        .rotation = .fromAxisAngle(.{ .x = 0, .y = 1, .z = 1 }, 0.6),
        .scale = .{ .x = 3, .y = 3, .z = -3 },
    };
    try expectSamePlacement(turned, parent.localize(parent.compose(turned)));
    try expectSamePlacement(turned, parent.compose(parent.localize(turned)));
}

test "the axes are the turned +x, +y and +z, unit whatever the scale" {
    const quarter: Transform3D = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = .fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, std.math.pi / 2.0), .scale = .{ .x = 5, .y = 5, .z = 5 } };
    // A quarter turn about +y: forward becomes +x, right becomes -z.
    try std.testing.expectApproxEqAbs(@as(f32, 1), quarter.forward().x, tolerance);
    try std.testing.expectApproxEqAbs(@as(f32, -1), quarter.right().z, tolerance);
    try std.testing.expectApproxEqAbs(@as(f32, 1), quarter.up().y, tolerance);
    try std.testing.expectApproxEqAbs(@as(f32, 1), Vector.length(turned.forward()), tolerance);
}

test "lerp is each end at 0 and 1, moved and turned halfway at 0.5" {
    const from: Transform3D = .{ .position = .{ .x = 1, .y = 0, .z = -1 }, .rotation = .fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, 0.2), .scale = .{ .x = 1, .y = 2, .z = 1 } };
    const to: Transform3D = .{ .position = .{ .x = 3, .y = 4, .z = 1 }, .rotation = .fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, 1.2), .scale = .{ .x = 3, .y = 2, .z = 1 } };
    try expectSamePlacement(from, lerp(from, to, 0));
    try expectSamePlacement(to, lerp(from, to, 1));
    try expectSamePlacement(.{
        .position = .{ .x = 2, .y = 2, .z = 0 },
        .rotation = .fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, 0.7),
        .scale = .{ .x = 2, .y = 2, .z = 1 },
    }, lerp(from, to, 0.5));
}

test "lerp takes a mirrored axis's scale at once" {
    const from: Transform3D = .identity;
    const to: Transform3D = .{ .position = .{ .x = 0, .y = 0, .z = 0 }, .scale = .{ .x = 1, .y = 1, .z = -1 } };
    try std.testing.expectEqual(@as(f32, -1), lerp(from, to, 0.1).scale.z);
}

//! A rotation in 3D, as a unit quaternion: `(x, y, z)` the axis scaled by the sine of half the turn,
//! `w` its cosine. What a 3D transform turns by (`Transform3D`); composed by `mul`, applied by
//! `rotate`, and made into a matrix by `mat4`. A turn about +z by an angle is exactly the 2D turn
//! (`math.rotate`): +x toward +y.

const std = @import("std");
const Vector = @import("vector.zig");
const Matrix = @import("matrix.zig");

const Vec3f = Vector.Vec3(f32);
const Mat3f = Matrix.Mat(3, 3, f32);
const Mat4f = Matrix.Mat(4, 4, f32);

const Quat = @This();

x: f32,
y: f32,
z: f32,
w: f32,

/// No turn.
pub const identity: Quat = .{ .x = 0, .y = 0, .z = 0, .w = 1 };

/// A turn of `angle` radians about `axis`, which need not be unit length; a zero axis is no turn.
pub fn fromAxisAngle(axis: Vec3f, angle: f32) Quat {
    const unit = Vector.normalize(axis);
    const half = angle / 2;
    const s = @sin(half);
    return .{ .x = unit.x * s, .y = unit.y * s, .z = unit.z * s, .w = @cos(half) };
}

/// `other` and then this: a point turned by the result is turned by `other` first. For unit
/// quaternions, a unit quaternion.
pub fn mul(self: Quat, other: Quat) Quat {
    return .{
        .x = self.w * other.x + self.x * other.w + self.y * other.z - self.z * other.y,
        .y = self.w * other.y - self.x * other.z + self.y * other.w + self.z * other.x,
        .z = self.w * other.z + self.x * other.y - self.y * other.x + self.z * other.w,
        .w = self.w * other.w - self.x * other.x - self.y * other.y - self.z * other.z,
    };
}

/// The opposite turn, for a unit quaternion.
pub fn conjugate(self: Quat) Quat {
    return .{ .x = -self.x, .y = -self.y, .z = -self.z, .w = self.w };
}

/// This scaled to length 1, which rounding drifts a composed rotation away from. A zero quaternion is
/// no turn.
pub fn normalize(self: Quat) Quat {
    const len = @sqrt(self.x * self.x + self.y * self.y + self.z * self.z + self.w * self.w);
    if (len == 0) return identity;
    return .{ .x = self.x / len, .y = self.y / len, .z = self.z / len, .w = self.w / len };
}

/// Whether this is unit length, within what rounding drifts a composed rotation by.
pub fn isUnit(self: Quat) bool {
    const squared = self.x * self.x + self.y * self.y + self.z * self.z + self.w * self.w;
    return @abs(squared - 1) < 1e-3;
}

/// `v` turned by this unit quaternion.
pub fn rotate(self: Quat, v: Vec3f) Vec3f {
    // v + 2w(q × v) + 2 q × (q × v), with q the vector part.
    const q: Vec3f = .{ .x = self.x, .y = self.y, .z = self.z };
    const t = Vector.mulScalar(Vector.cross3(q, v), 2);
    return Vector.add(Vector.add(v, Vector.mulScalar(t, self.w)), Vector.cross3(q, t));
}

/// This unit quaternion's turn as a column-major 4×4 matrix: its columns where it sends +x, +y and +z.
pub fn mat4(self: Quat) Mat4f {
    const x = self.x;
    const y = self.y;
    const z = self.z;
    const w = self.w;
    return .{
        .{ 1 - 2 * (y * y + z * z), 2 * (x * y + z * w), 2 * (x * z - y * w), 0 },
        .{ 2 * (x * y - z * w), 1 - 2 * (x * x + z * z), 2 * (y * z + x * w), 0 },
        .{ 2 * (x * z + y * w), 2 * (y * z - x * w), 1 - 2 * (x * x + y * y), 0 },
        .{ 0, 0, 0, 1 },
    };
}

/// This unit quaternion's turn as a column-major 3×3 matrix: its columns where it sends +x, +y and +z.
/// What turns many vectors at once, or a tensor (`R·M·Rᵀ`), more cheaply than `rotate` each time.
pub fn mat3(self: Quat) Mat3f {
    const m = self.mat4();
    return .{ .{ m[0][0], m[0][1], m[0][2] }, .{ m[1][0], m[1][1], m[1][2] }, .{ m[2][0], m[2][1], m[2][2] } };
}

/// This turn carried on by a spin of `angular_velocity` — its axis the direction, its length radians per
/// second, in world space — for `dt` seconds: the spin's own turn applied after this one, exactly as a
/// constant spin turns, and renormalized.
pub fn integrate(self: Quat, angular_velocity: Vec3f, dt: f32) Quat {
    const speed = Vector.length(angular_velocity);
    if (speed == 0) return self;
    return fromAxisAngle(angular_velocity, speed * dt).mul(self).normalize();
}

/// The turn `t` of the way from `from` to `to`, both unit quaternions, along the shorter arc at an even
/// angular speed: `from` at 0, `to` at 1, as a turn. A quaternion and its negation are one turn, so
/// the arc is taken from whichever of `to` and `−to` is nearer `from`. Unit length.
pub fn slerp(from: Quat, to: Quat, t: f32) Quat {
    var cos_angle = from.x * to.x + from.y * to.y + from.z * to.z + from.w * to.w;
    const sign: f32 = if (cos_angle < 0) -1 else 1;
    cos_angle *= sign;
    // Nearly one turn: the sine below would be near zero, and a straight blend is as good.
    var from_weight = 1 - t;
    var to_weight = t;
    if (cos_angle < 1 - 1e-5) {
        const angle = std.math.acos(cos_angle);
        const sin_angle = @sin(angle);
        from_weight = @sin((1 - t) * angle) / sin_angle;
        to_weight = @sin(t * angle) / sin_angle;
    }
    to_weight *= sign;
    return (Quat{
        .x = from.x * from_weight + to.x * to_weight,
        .y = from.y * from_weight + to.y * to_weight,
        .z = from.z * from_weight + to.z * to_weight,
        .w = from.w * from_weight + to.w * to_weight,
    }).normalize();
}

/// The turn of Euler angles, in radians: `angles.y` about +y, then `angles.x` about the turned +x, then
/// `angles.z` about the turned +z — yaw, pitch and roll, the order a camera flies in, so a turn about
/// +x alone is a pitch and its sign the axis's (positive turns +y toward +z, down for a camera).
pub fn fromEuler(angles: Vec3f) Quat {
    return fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, angles.y)
        .mul(fromAxisAngle(.{ .x = 1, .y = 0, .z = 0 }, angles.x))
        .mul(fromAxisAngle(.{ .x = 0, .y = 0, .z = 1 }, angles.z));
}

/// This unit quaternion's Euler angles in `fromEuler`'s order, in radians: `x` in [−π/2, π/2], `y` and
/// `z` in [−π, π]. Straight up or down (`x` at ±π/2) a roll and a yaw turn alike, so the roll is 0
/// there and the yaw carries the whole turn.
pub fn toEuler(self: Quat) Vec3f {
    const x = self.x;
    const y = self.y;
    const z = self.z;
    const w = self.w;
    // The matrix of yaw · pitch · roll, by row and column: m12 is −sin(pitch), m02 and m22 the yaw's
    // sine and cosine times the pitch's cosine, m10 and m11 the roll's.
    const m12 = 2 * (y * z - x * w);
    const pitch = std.math.asin(std.math.clamp(-m12, -1, 1));
    if (@abs(m12) > 1 - 1e-6) {
        const m00 = 1 - 2 * (y * y + z * z);
        const m20 = 2 * (x * z - y * w);
        return .{ .x = pitch, .y = std.math.atan2(-m20, m00), .z = 0 };
    }
    const m02 = 2 * (x * z + y * w);
    const m22 = 1 - 2 * (x * x + y * y);
    const m10 = 2 * (x * y + z * w);
    const m11 = 1 - 2 * (x * x + z * z);
    return .{ .x = pitch, .y = std.math.atan2(m02, m22), .z = std.math.atan2(m10, m11) };
}

/// The turn that sends +z to `forward` with +y as near to `up` as it can be — what faces a camera or a
/// light along a direction. Neither need be unit length. An `up` along `forward` says nothing of the
/// roll, so +z stands in for it, or +x when `forward` is along +z.
pub fn fromLookDirection(forward: Vec3f, up: Vec3f) Quat {
    const f = Vector.normalize(forward);
    var side = Vector.cross3(up, f);
    if (Vector.length(side) < 1e-6) {
        const fallback: Vec3f = if (@abs(f.z) < 0.999) .{ .x = 0, .y = 0, .z = 1 } else .{ .x = 1, .y = 0, .z = 0 };
        side = Vector.cross3(fallback, f);
    }
    const r = Vector.normalize(side);
    const u = Vector.cross3(f, r);
    return fromBasis(r, u, f);
}

/// The turn whose matrix's columns are `r`, `u` and `f` — where it sends +x, +y and +z — an orthonormal
/// basis of the same handedness as they are: the rotation of a matrix with no skew, its columns scaled
/// to length 1.
pub fn fromBasis(r: Vec3f, u: Vec3f, f: Vec3f) Quat {
    // The largest of w, x, y and z is found first, so no division is by a value near zero.
    const trace = r.x + u.y + f.z;
    if (trace > 0) {
        const s = @sqrt(trace + 1) * 2;
        return (Quat{ .w = 0.25 * s, .x = (u.z - f.y) / s, .y = (f.x - r.z) / s, .z = (r.y - u.x) / s }).normalize();
    } else if (r.x > u.y and r.x > f.z) {
        const s = @sqrt(1 + r.x - u.y - f.z) * 2;
        return (Quat{ .w = (u.z - f.y) / s, .x = 0.25 * s, .y = (u.x + r.y) / s, .z = (f.x + r.z) / s }).normalize();
    } else if (u.y > f.z) {
        const s = @sqrt(1 + u.y - r.x - f.z) * 2;
        return (Quat{ .w = (f.x - r.z) / s, .x = (u.x + r.y) / s, .y = 0.25 * s, .z = (f.y + u.z) / s }).normalize();
    } else {
        const s = @sqrt(1 + f.z - r.x - u.y) * 2;
        return (Quat{ .w = (r.y - u.x) / s, .x = (f.x + r.z) / s, .y = (f.y + u.z) / s, .z = 0.25 * s }).normalize();
    }
}

const tolerance = 1e-5;

fn expectVec(expected: Vec3f, actual: Vec3f) !void {
    try std.testing.expectApproxEqAbs(expected.x, actual.x, tolerance);
    try std.testing.expectApproxEqAbs(expected.y, actual.y, tolerance);
    try std.testing.expectApproxEqAbs(expected.z, actual.z, tolerance);
}

test "a turn about z is the 2D turn: +x toward +y" {
    const angle: f32 = 0.7;
    const turned = fromAxisAngle(.{ .x = 0, .y = 0, .z = 1 }, angle).rotate(.{ .x = 2, .y = -1, .z = 3 });
    const flat = @import("transform.zig").rotate(.{ .x = 2, .y = -1 }, angle);
    try expectVec(.{ .x = flat.x, .y = flat.y, .z = 3 }, turned);
    // A quarter turn about +y sends +z to +x, and about +x sends +y to +z.
    try expectVec(.{ .x = 1, .y = 0, .z = 0 }, fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, std.math.pi / 2.0).rotate(.{ .x = 0, .y = 0, .z = 1 }));
    try expectVec(.{ .x = 0, .y = 0, .z = 1 }, fromAxisAngle(.{ .x = 1, .y = 0, .z = 0 }, std.math.pi / 2.0).rotate(.{ .x = 0, .y = 1, .z = 0 }));
}

test "mul turns by the right-hand one first, and its matrix is the product of theirs" {
    const a = fromAxisAngle(.{ .x = 1, .y = 2, .z = -0.5 }, 1.1);
    const b = fromAxisAngle(.{ .x = -0.3, .y = 0.4, .z = 1 }, -2.3);
    const v: Vec3f = .{ .x = 0.25, .y = -1.5, .z = 2 };
    try expectVec(a.rotate(b.rotate(v)), a.mul(b).rotate(v));
    const product = Matrix.mulMat(a.mat4(), b.mat4());
    const composed = a.mul(b).mat4();
    inline for (0..4) |column| inline for (0..4) |row| try std.testing.expectApproxEqAbs(product[column][row], composed[column][row], tolerance);
    // The matrix applies the same turn as `rotate`, and the conjugate undoes it.
    const through = Matrix.mulVec(a.mat4(), Vector.Vec4(f32){ .x = v.x, .y = v.y, .z = v.z, .w = 1 });
    try expectVec(a.rotate(v), .{ .x = through.x, .y = through.y, .z = through.z });
    try expectVec(v, a.conjugate().rotate(a.rotate(v)));
}

test "a turn keeps lengths" {
    const q = fromAxisAngle(.{ .x = 3, .y = -1, .z = 2 }, 2.9);
    const v: Vec3f = .{ .x = -4, .y = 0.5, .z = 1.25 };
    try std.testing.expectApproxEqAbs(Vector.length(v), Vector.length(q.rotate(v)), tolerance);
    try std.testing.expect(q.isUnit());
    try std.testing.expect(!(Quat{ .x = 1, .y = 1, .z = 0, .w = 0 }).isUnit());
}

test "a look direction sends +z to it, with +y as near its up as it can be" {
    const forward: Vec3f = .{ .x = 1, .y = -0.5, .z = 2 };
    const up: Vec3f = .{ .x = 0, .y = 1, .z = 0 };
    const q = fromLookDirection(forward, up);
    try expectVec(Vector.normalize(forward), q.rotate(.{ .x = 0, .y = 0, .z = 1 }));
    const turned_up = q.rotate(.{ .x = 0, .y = 1, .z = 0 });
    // Up stays in the plane of `up` and `forward`, on `up`'s side, square to forward.
    try std.testing.expectApproxEqAbs(@as(f32, 0), Vector.dot(turned_up, Vector.cross3(up, forward)), tolerance);
    try std.testing.expect(Vector.dot(turned_up, up) > 0);
    try std.testing.expectApproxEqAbs(@as(f32, 0), Vector.dot(turned_up, Vector.normalize(forward)), tolerance);
    // Right is +x's image, square to both: the space keeps its handedness.
    try expectVec(Vector.cross3(turned_up, Vector.normalize(forward)), q.rotate(.{ .x = 1, .y = 0, .z = 0 }));
    // Looking along +z with +y up is no turn.
    const none = fromLookDirection(.{ .x = 0, .y = 0, .z = 1 }, up);
    try expectVec(.{ .x = 1, .y = 0, .z = 0 }, none.rotate(.{ .x = 1, .y = 0, .z = 0 }));
    try expectVec(.{ .x = 0, .y = 1, .z = 0 }, none.rotate(.{ .x = 0, .y = 1, .z = 0 }));
}

test "a look direction along its up still turns +z to it, the same way every time" {
    for ([_]Vec3f{ .{ .x = 0, .y = 1, .z = 0 }, .{ .x = 0, .y = -1, .z = 0 }, .{ .x = 0, .y = 0, .z = 1 } }) |forward| {
        const q = fromLookDirection(forward, forward);
        try expectVec(forward, q.rotate(.{ .x = 0, .y = 0, .z = 1 }));
        try std.testing.expect(q.isUnit());
        try std.testing.expectEqual(q, fromLookDirection(forward, forward));
    }
}

test "Euler angles: each alone turns about its own axis" {
    try expectQuatTurn(fromAxisAngle(.{ .x = 1, .y = 0, .z = 0 }, 0.4), fromEuler(.{ .x = 0.4, .y = 0, .z = 0 }));
    try expectQuatTurn(fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, -1.2), fromEuler(.{ .x = 0, .y = -1.2, .z = 0 }));
    try expectQuatTurn(fromAxisAngle(.{ .x = 0, .y = 0, .z = 1 }, 2.5), fromEuler(.{ .x = 0, .y = 0, .z = 2.5 }));
}

test "Euler angles are yaw, pitch and roll: +z faces the yaw and pitch, and the roll turns about it" {
    // Where +z goes is read back the way a flying camera reads its view: yaw as atan2(x, z), and the
    // pitch upward as asin(y), which is a negative turn about +x.
    const yaw: f32 = 2.2;
    const up: f32 = 0.6;
    for ([_]f32{ 0, 1.3, -2.9 }) |roll| {
        const q = fromEuler(.{ .x = -up, .y = yaw, .z = roll });
        const forward = q.rotate(.{ .x = 0, .y = 0, .z = 1 });
        try std.testing.expectApproxEqAbs(yaw, std.math.atan2(forward.x, forward.z), tolerance);
        try std.testing.expectApproxEqAbs(up, std.math.asin(forward.y), tolerance);
    }
    // With no roll the right stays level, as a flying camera's does.
    try std.testing.expectApproxEqAbs(@as(f32, 0), fromEuler(.{ .x = -up, .y = yaw, .z = 0 }).rotate(.{ .x = 1, .y = 0, .z = 0 }).y, tolerance);
}

test "Euler angles read back as they were made, short of straight up or down" {
    var prng: std.Random.DefaultPrng = .init(9);
    const random = prng.random();
    for (0..500) |_| {
        const angles: Vec3f = .{
            .x = (random.float(f32) * 2 - 1) * 1.5,
            .y = (random.float(f32) * 2 - 1) * std.math.pi * 0.999,
            .z = (random.float(f32) * 2 - 1) * std.math.pi * 0.999,
        };
        try expectVecWithin(angles, fromEuler(angles).toEuler(), 1e-3);
    }
}

test "straight up or down, the angles read back turn the same, the roll 0" {
    for ([_]f32{ std.math.pi / 2.0, -std.math.pi / 2.0 }) |pitch| {
        const q = fromEuler(.{ .x = pitch, .y = 0.7, .z = -0.4 });
        const angles = q.toEuler();
        try std.testing.expectEqual(@as(f32, 0), angles.z);
        try std.testing.expectApproxEqAbs(pitch, angles.x, 1e-3);
        try expectQuatTurn(q, fromEuler(angles));
        try std.testing.expectEqual(angles, q.toEuler());
    }
}

test "the 3x3 matrix turns as rotate does" {
    const q = fromAxisAngle(.{ .x = 0.3, .y = -1, .z = 2 }, 1.7);
    const m = q.mat3();
    const v: Vec3f = .{ .x = 1.5, .y = -0.25, .z = 3 };
    const turned = Matrix.mulVec(m, v);
    try expectVec(q.rotate(v), turned);
    // Its transpose turns back.
    try expectVec(v, Matrix.mulVec(Matrix.transpose(m), turned));
}

test "integrating a spin turns about its axis by its speed times the time, in any number of steps" {
    const spin: Vec3f = .{ .x = 0, .y = 2, .z = 0 };
    const start = fromAxisAngle(.{ .x = 1, .y = 0, .z = 0 }, 0.3);
    // Two radians a second about +y for half a second is one radian about +y, after the start.
    try expectQuatTurn(fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, 1).mul(start), start.integrate(spin, 0.5));
    // Ten steps of a twentieth of a second come to the same, since a constant spin composes exactly.
    var stepped = start;
    for (0..10) |_| stepped = stepped.integrate(spin, 0.05);
    try expectQuatTurn(start.integrate(spin, 0.5), stepped);
    try std.testing.expect(stepped.isUnit());
    // A slanted spin: the axis stays put, everything else turns about it.
    const slanted: Vec3f = .{ .x = 1, .y = -2, .z = 0.5 };
    const turned = identity.integrate(slanted, 0.25);
    try expectVec(slanted, turned.rotate(slanted));
    try expectQuatTurn(fromAxisAngle(slanted, Vector.length(slanted) * 0.25), turned);
    // No spin is no change at all.
    try std.testing.expectEqual(start, start.integrate(.{ .x = 0, .y = 0, .z = 0 }, 1));
}

fn expectVecWithin(expected: Vec3f, actual: Vec3f, within: f32) !void {
    try std.testing.expectApproxEqAbs(expected.x, actual.x, within);
    try std.testing.expectApproxEqAbs(expected.y, actual.y, within);
    try std.testing.expectApproxEqAbs(expected.z, actual.z, within);
}

/// Two quaternions turn every point alike: each axis goes where the other sends it.
fn expectQuatTurn(expected: Quat, actual: Quat) !void {
    inline for (.{ Vec3f{ .x = 1, .y = 0, .z = 0 }, Vec3f{ .x = 0, .y = 1, .z = 0 }, Vec3f{ .x = 0, .y = 0, .z = 1 } }) |axis| {
        try expectVecWithin(expected.rotate(axis), actual.rotate(axis), 1e-3);
    }
}

/// The angle of the turn from `a` to `b`, in radians, 0 up to π.
fn angleBetween(a: Quat, b: Quat) f32 {
    const d = @abs(a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w);
    return 2 * std.math.acos(@min(d, 1));
}

test "slerp is each end at 0 and 1, and halfway in angle at 0.5, unit length" {
    const from = fromAxisAngle(.{ .x = 0.2, .y = 1, .z = -0.3 }, 0.4);
    const to = fromAxisAngle(.{ .x = 1, .y = -0.5, .z = 0.1 }, 2.1);
    try std.testing.expectApproxEqAbs(@as(f32, 0), angleBetween(from, slerp(from, to, 0)), 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 0), angleBetween(to, slerp(from, to, 1)), 1e-3);
    const half = slerp(from, to, 0.5);
    try std.testing.expect(half.isUnit());
    const whole = angleBetween(from, to);
    try std.testing.expectApproxEqAbs(whole / 2, angleBetween(from, half), 1e-3);
    try std.testing.expectApproxEqAbs(whole / 2, angleBetween(half, to), 1e-3);
    // A quarter of the way is a quarter of the angle: an even speed, not a straight blend's.
    try std.testing.expectApproxEqAbs(whole / 4, angleBetween(from, slerp(from, to, 0.25)), 1e-3);
}

test "slerp takes the shorter arc: a turn and its negation blend without turning" {
    const turn = fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, 1.3);
    const negated: Quat = .{ .x = -turn.x, .y = -turn.y, .z = -turn.z, .w = -turn.w };
    try std.testing.expectApproxEqAbs(@as(f32, 0), angleBetween(turn, slerp(turn, negated, 0.5)), 1e-3);
    // From a sixth of a turn one way to a sixth the other, through no turn, not the half turn.
    const left = fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, std.math.pi / 3.0);
    const right = fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, -std.math.pi / 3.0);
    try std.testing.expectApproxEqAbs(@as(f32, 0), angleBetween(identity, slerp(left, right, 0.5)), 1e-3);
    // Expressed the long way round, the same pair still meets in the middle at no turn.
    const right_long: Quat = .{ .x = -right.x, .y = -right.y, .z = -right.z, .w = -right.w };
    try std.testing.expectApproxEqAbs(@as(f32, 0), angleBetween(identity, slerp(left, right_long, 0.5)), 1e-3);
}

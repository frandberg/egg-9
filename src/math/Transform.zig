const Vector = @import("Vector.zig");
const Matrix = @import("Matrix.zig");
const std = @import("std");

const Vec = Vector.Vec;

const Vec2f = Vec(2, f32);
const Vec3f = Vec(3, f32);
const Mat4f = Matrix.Mat4f;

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

    /// The unit quad's corners — `(±0.5, ±0.5)` — under this transform, anticlockwise from the bottom
    /// left: where a quad drawn with it lands. What an editor outlines a sprite with.
    pub fn corners(self: Transform2D) [4]Vec2f {
        const c = @cos(self.rotation);
        const s = @sin(self.rotation);
        const signs = [4][2]f32{ .{ -0.5, -0.5 }, .{ 0.5, -0.5 }, .{ 0.5, 0.5 }, .{ -0.5, 0.5 } };
        var result: [4]Vec2f = undefined;
        for (&result, signs) |*corner, sign| {
            const x = sign[0] * self.scale.x;
            const y = sign[1] * self.scale.y;
            corner.* = .{ .x = self.translation.x + x * c - y * s, .y = self.translation.y + x * s + y * c };
        }
        return result;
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

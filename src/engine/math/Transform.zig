const Vector = @import("Vector.zig");
const Matrix = @import("Matrix.zig");

const Vec = Vector.Vec;

const Vec2f = Vec(2, f32);
const Mat3f = Matrix.Mat(3, 3, f32);

pub const Transform2D = struct {
    translation: Vec2f,
    scale: Vec2f,
    rotation: f32,

    pub fn mat3(self: Transform2D) Mat3f {
        const c = @cos(self.rotation);
        const s = @sin(self.rotation);

        return .{
            .{ .x = c * self.scale.x, .y = s * self.scale.x, .z = 0.0 },
            .{ .x = -s * self.scale.y, .y = c * self.scale.y, .z = 0.0 },
            .{ .x = self.translation.x, .y = self.translation.y, .z = 1.0 },
        };
    }
};

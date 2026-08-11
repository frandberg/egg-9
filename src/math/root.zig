const std = @import("std");

pub const Vector = @import("Vector.zig");
pub const Matrix = @import("Matrix.zig");
pub const Transform = @import("Transform.zig");

pub const Geometry = @import("Geometry.zig");

pub const Vec = Vector.Vec;
pub const Mat = Matrix.Mat;

pub const Vec2f = Vector.Vec2(f32);
pub const Vec3f = Vector.Vec3(f32);
pub const Vec4f = Vector.Vec4(f32);

pub const Mat2f = Matrix.Mat(2, 2, f32);
pub const Mat3f = Matrix.Mat(3, 3, f32);
pub const Mat4f = Matrix.Mat(4, 4, f32);

pub const Dimension = Geometry.Dimension;
pub const Transform2D = Transform.Transform2D;

pub const Recti = Geometry.Recti;
pub const Rectf = Geometry.Rectf;

pub const Viewport = Geometry.Viewport;

pub const Size2Du = Geometry.Size2Du;
pub const Size2Df = Geometry.Size2Df;

pub const AABB2 = Geometry.AABB2;
pub const AABB3 = Geometry.AABB3;

pub const AABB2f = AABB2(f32);
pub const AABB3f = AABB3(f32);

pub const Quad2D = Geometry.Quad2D;
pub const Quad3D = Geometry.Quad3D;

pub const Color = @import("Color.zig");

pub const edge2D = Geometry.edge2D;

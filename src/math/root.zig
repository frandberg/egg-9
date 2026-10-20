const std = @import("std");

pub const Vector = @import("vector.zig");
pub const Matrix = @import("matrix.zig");
/// `Transform2D` and `rotate`, flat below; the file's namespace is not a second spelling of them.
const Transform = @import("transform.zig");
/// Sizes, rectangles, boxes and quads, flat below.
const Geometry = @import("geometry.zig");

pub const Vec = Vector.Vec;
pub const Mat = Matrix.Mat;

pub const Vec2f = Vector.Vec2(f32);
pub const Vec3f = Vector.Vec3(f32);
pub const Vec4f = Vector.Vec4(f32);

pub const Mat4f = Matrix.Mat4f;

pub const Dimension = Geometry.Dimension;
pub const Transform2D = Transform.Transform2D;
/// A grid of cells placed in the world, rows counting down — where a tilemap's cells are. See `Grid.zig`.
pub const Grid = @import("Grid.zig");
/// A 2D vector turned anticlockwise by an angle in radians — the one place a turn is written.
pub const rotate = Transform.rotate;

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
/// A circle as an even polygon of as many points as it is given. See `geometry.zig`.
pub const outlineCircle = Geometry.outlineCircle;
pub const Quad3D = Geometry.Quad3D;

const color = @import("color.zig");
pub const Color = color.Color;
/// The sRGB transfer curve, per channel. See `color.zig`.
pub const srgbToLinear = color.srgbToLinear;
pub const linearToSrgb = color.linearToSrgb;

test {
    // Zig only collects tests from files the root pulls in *for analysis* — a `pub const` import is
    // not enough, which is why all fifteen of these ran nowhere even once `math` had a test step.
    // Same block `core/root.zig` and `assets/root.zig` carry, for the same reason. Named one by one
    // rather than relying on `Transform.zig` to drag the other two in transitively.
    _ = @import("geometry.zig");
    _ = @import("vector.zig");
    _ = @import("matrix.zig");
    _ = @import("transform.zig");
    _ = @import("Grid.zig");
    _ = @import("color.zig");
}

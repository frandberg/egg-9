/// Vectors of any length and element type (`Vector.Vec`) and the operations on them.
pub const Vector = @import("vector.zig");
/// Column-major matrices of any size and element type (`Matrix.Mat`) and the operations on them.
pub const Matrix = @import("matrix.zig");
// Private: `Transform2D`, `rotate` and the geometry types are exported flat below, and a public
// file namespace would be a second spelling of each.
const Transform = @import("transform.zig");
const Geometry = @import("geometry.zig");

pub const Vec2f = Vector.Vec2(f32);
pub const Vec3f = Vector.Vec3(f32);
pub const Vec4f = Vector.Vec4(f32);

pub const Mat2f = Matrix.Mat(2, 2, f32);
pub const Mat3f = Matrix.Mat(3, 3, f32);
pub const Mat4f = Matrix.Mat(4, 4, f32);

pub const Dimension = Geometry.Dimension;
/// A rotation in 3D, as a unit quaternion. See `Quat.zig`.
pub const Quat = @import("Quat.zig");
pub const Transform2D = Transform.Transform2D;
/// A 3D placement: scaled, turned by a `Quat`, moved. See `Transform3D.zig`.
pub const Transform3D = @import("Transform3D.zig");
/// A grid of cells placed in the world, rows counting down — where a tilemap's cells are. See `Grid.zig`.
pub const Grid = @import("Grid.zig");
/// A 2D vector turned counterclockwise by an angle in radians — the one place a turn is written.
pub const rotate = Transform.rotate;
/// Easing curves from 0 at 0 to 1 at 1: Penner's family and CSS's cubic Bézier. See `easing.zig`.
pub const easing = @import("easing.zig");
/// View space onto clip space, orthographic or perspective. See `projection.zig`.
pub const makeOrthographic = @import("projection.zig").makeOrthographic;
pub const makePerspective = @import("projection.zig").makePerspective;

pub const Recti = Geometry.Recti;
pub const Rectf = Geometry.Rectf;

pub const Viewport = Geometry.Viewport;

pub const Size2Du = Geometry.Size2Du;
pub const Size2Df = Geometry.Size2Df;

pub const AABB2 = Geometry.AABB2;
pub const AABB3 = Geometry.AABB3;

pub const AABB2f = AABB2(f32);
pub const AABB3f = AABB3(f32);
/// A ray, and where it meets a box or a triangle. See `geometry.zig`.
pub const Ray3 = Geometry.Ray3;
pub const Ray3f = Ray3(f32);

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
    // Zig collects tests only from files the root pulls in *for analysis* — a `pub const` import is
    // not enough — so every file is named here, none left to arrive through another's imports.
    _ = @import("geometry.zig");
    _ = @import("vector.zig");
    _ = @import("matrix.zig");
    _ = @import("transform.zig");
    _ = @import("Grid.zig");
    _ = @import("color.zig");
    _ = @import("Quat.zig");
    _ = @import("Transform3D.zig");
    _ = @import("projection.zig");
    _ = @import("easing.zig");
}

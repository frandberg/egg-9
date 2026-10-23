//! Shapes: the `Shape` component — a rectangle or a circle in one colour, filled or outlined — and
//! drawing one as solid quads, a circle cut to its ellipse (`Renderer2D.Quad.Coverage.ellipse`).
//! Plural for the reason `sprites.zig` is: `shape.zig` beside `Shape.zig` is one file on a
//! case-insensitive disk.

/// The shape component: what an authored entity draws as a plain shape.
pub const Shape = @import("Shape.zig");
/// Shapes kept and drawn, each reached by a handle. See `ShapeSet.zig`.
pub const ShapeSet = @import("ShapeSet.zig");
const quads = @import("quads.zig");
/// Where and how a shape is drawn.
pub const Placement = quads.Placement;
/// The most quads one shape makes.
pub const max_quads = quads.max_quads;
/// The quads that draw a shape, to keep.
pub const makeQuads = quads.makeQuads;
/// Draws a shape into a renderer's frame, immediately.
pub const draw = quads.draw;

test {
    _ = @import("Shape.zig");
    _ = @import("quads.zig");
    _ = @import("ShapeSet.zig");
}

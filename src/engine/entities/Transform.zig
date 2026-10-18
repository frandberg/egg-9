//! Where an entity is, which way it turns and how large it is: the engine's standard placement
//! component. `z` is depth — farther is larger, and `Renderer2D` draws farthest first.
//!
//! Applied scale, then rotation, then position, as any transform is.
//!
//! The standard component every system consumes (`entities`), so it sits below them: the renderer
//! and physics read it, and neither owns it.

const math = @import("math");

const Transform = @This();

position: math.Vec3f,
/// Radians, anticlockwise.
rotation: f32 = 0,
/// Per axis, in the entity's own frame, multiplying what it draws and what it collides with: a
/// sprite's size, a tilemap's cells, a body's collider (`physics.Collider.scaled`). Negative flips.
///
/// Added after files existed, so it defaults to `{1, 1}` and every file written before it loads
/// unchanged. It used to be left out on purpose — "a sprite's size comes from its art and a
/// collider's from its own shape" — and both halves still hold: the art's size is its
/// `pixels_per_unit`, the shape's its own extents. Scale is the third thing, an authored choice
/// about *this* entity, which an editor's scale handle has to have somewhere to write.
scale: math.Vec2f = .{ .x = 1, .y = 1 },

pub fn xy(self: Transform) math.Vec2f {
    return .{ .x = self.position.x, .y = self.position.y };
}

/// The same placement as a `math.Transform2D`, depth included — for maths written against that
/// type: a grid's placement, a quad's.
pub fn transform2D(self: Transform) math.Transform2D {
    return .{ .translation = self.position, .rotation = self.rotation, .scale = self.scale };
}

/// The grid this transform places: cell (0, 0)'s centre at its position, a cell `pitch` of its own
/// units, turned and stretched with it — a tilemap's, with its map's `cell_size`.
pub fn grid(self: Transform, pitch: f32) math.Grid {
    return .{ .placement = self.transform2D(), .pitch = pitch };
}

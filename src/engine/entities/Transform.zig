//! Where an entity is, which way it turns and how large it is, relative to its parent — or to the
//! world when it has none: the engine's standard placement component. `z` is depth — farther is
//! larger, and `Renderer2D` draws farthest first. Components are placed by the world placement
//! computed from it (`WorldTransform`, `scene.Hierarchy`), never by this.
//!
//! Applied scale, then rotation, then position, as any transform is.

const math = @import("math");

const Transform = @This();

position: math.Vec3f,
/// Radians, anticlockwise.
rotation: f32 = 0,
/// Per axis, in the entity's own frame, multiplying what it draws and what it collides with: a
/// sprite's size, a tilemap's cells, a body's collider (`physics.Collider.scaled`). Negative flips.
/// On top of the art's own size (its atlas's `pixels_per_unit`) and the collider's own extents.
/// A file without it loads at `{1, 1}`.
scale: math.Vec2f = .{ .x = 1, .y = 1 },

pub fn xy(self: Transform) math.Vec2f {
    return .{ .x = self.position.x, .y = self.position.y };
}

/// The same placement as a `math.Transform2D`, depth included — for maths written against that
/// type: a grid's placement, a quad's.
pub fn transform2D(self: Transform) math.Transform2D {
    return .{ .translation = self.position, .rotation = self.rotation, .scale = self.scale };
}

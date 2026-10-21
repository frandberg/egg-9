//! Where an entity is in the world, which way it turns there and how large it is: its authored
//! `Transform` placed in its parent's world transform, all the way up. Computed, never stored — what
//! every system that places a component takes (`Sprite.placeAt`, `Text.placeAt`, `Light.placeAt`, a
//! tilemap's `grid`), so an authored transform handed to one is a compile error rather than a child
//! drawn at its offset from the world's origin.
//!
//! **A type, not a flag on `Transform`.** Every authored transform is relative to its entity's parent,
//! or to the world when it has none; which, is the one thing the entity's parent says. A flag saying
//! "local" or "world" would be a second statement of it, able to disagree with the first. What
//! differs is the stored value and the computed one, and that is a difference of type.

const math = @import("math");
const Transform = @import("Transform.zig");

const WorldTransform = @This();

/// `z` is depth, as in `Transform`: farther is larger, and `Renderer2D` draws farthest first.
position: math.Vec3f,
/// Radians, anticlockwise.
rotation: f32,
/// Per axis, negative flips: what the entity's own scale and every ancestor's make together.
scale: math.Vec2f,

/// A world placement means nothing in a file: it is computed from authored transforms each time.
pub const live_only = "a world placement computed from authored transforms; a scene stores each entity's `transform`, relative to its parent";

/// The world placement of an entity that has no parent, whose transform is relative to the world.
pub fn fromRoot(transform: Transform) WorldTransform {
    return .{ .position = transform.position, .rotation = transform.rotation, .scale = transform.scale };
}

pub fn fromTransform2D(placement: math.Transform2D) WorldTransform {
    return .{ .position = placement.translation, .rotation = placement.rotation, .scale = placement.scale };
}

pub fn xy(self: WorldTransform) math.Vec2f {
    return .{ .x = self.position.x, .y = self.position.y };
}

/// The same placement as a `math.Transform2D`, depth included — for maths written against that
/// type: composing, a grid's placement, a quad's.
pub fn transform2D(self: WorldTransform) math.Transform2D {
    return .{ .translation = self.position, .rotation = self.rotation, .scale = self.scale };
}

/// The grid this placement lays out: cell (0, 0)'s centre at its position, a cell `pitch` of its own
/// units, turned and stretched with it — a tilemap's, with its map's `cell_size`.
pub fn grid(self: WorldTransform, pitch: f32) math.Grid {
    return .{ .placement = self.transform2D(), .pitch = pitch };
}

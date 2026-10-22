//! The engine's shape component: a rectangle or a circle in one colour, filled or outlined, drawn at
//! the entity's world placement (`entities.WorldTransform`) — its centre the entity's position, turned
//! with it. What the shape is, with its size, is its variant of `kind`.

const std = @import("std");
const math = @import("math");
const WorldTransform = @import("../../entities/entities.zig").WorldTransform;
const Placement = @import("quads.zig").Placement;

/// What shape it is, with its size.
kind: Kind = .{ .rectangle = .{} },
/// Linear colour, as every tint is (`math.Color`).
color: math.Color = .white,
/// Drawn as a stroke this wide inside its edge; `null` fills it.
outline: ?Outline = null,
/// Out of the light: drawn at its own colour in a lit scene (`Renderer2D.Quad.unlit`).
unlit: bool = false,

pub const Kind = union(enum) {
    rectangle: Rectangle,
    circle: Circle,
};

pub const Rectangle = struct {
    /// Its width and height, in world units before the entity's scale.
    size: math.Vec2f = .{ .x = 1, .y = 1 },
};

pub const Circle = struct {
    /// In world units before the entity's scale.
    radius: f32 = 0.5,
};

pub const Outline = struct {
    /// In world units before the entity's scale. As wide as half the shape or wider, it fills it.
    width: f32 = 0.05,
};

/// Where `shape.draw` and `shape.makeQuads` should draw this shape for an entity placed at `world`:
/// a rectangle stretched by the scale per axis, mirrored by its sign; a circle, and every stroke,
/// scaled by the larger of its axes — a circle stays round.
pub fn placeAt(self: @This(), world: WorldTransform) Placement {
    const larger = @max(@abs(world.scale.x), @abs(world.scale.y));
    const scale: math.Vec2f = switch (self.kind) {
        .rectangle => |rectangle| .{ .x = rectangle.size.x * world.scale.x, .y = rectangle.size.y * world.scale.y },
        .circle => |circle| .{ .x = 2 * circle.radius * larger, .y = 2 * circle.radius * larger },
    };
    return .{
        .transform = .{ .translation = world.position, .rotation = world.rotation, .scale = scale },
        .form = switch (self.kind) {
            .rectangle => .rectangle,
            .circle => .ellipse,
        },
        .color = self.color,
        .outline = if (self.outline) |outline| outline.width * larger else null,
        .unlit = self.unlit,
    };
}

test "a rectangle is stretched per axis and mirrored by its entity, a circle scaled by the larger axis" {
    const world = WorldTransform{ .position = .{ .x = 3, .y = 4, .z = 0.5 }, .rotation = 0.25, .scale = .{ .x = -2, .y = 3 } };
    const rectangle: @This() = .{ .kind = .{ .rectangle = .{ .size = .{ .x = 1.5, .y = 0.5 } } }, .outline = .{ .width = 0.1 } };
    const box = rectangle.placeAt(world);
    try std.testing.expectEqual(math.Vec3f{ .x = 3, .y = 4, .z = 0.5 }, box.transform.translation);
    try std.testing.expectEqual(@as(f32, 0.25), box.transform.rotation);
    try std.testing.expectEqual(math.Vec2f{ .x = -3, .y = 1.5 }, box.transform.scale);
    try std.testing.expectEqual(.rectangle, box.form);
    try std.testing.expectApproxEqAbs(@as(f32, 0.3), box.outline.?, 1e-6);

    const circle: @This() = .{ .kind = .{ .circle = .{ .radius = 0.5 } }, .color = .{ .r = 1, .g = 0, .b = 0, .a = 1 }, .unlit = true };
    const round = circle.placeAt(world);
    // A diameter of 1, by the larger axis, 3: round, whatever the other axis or its sign.
    try std.testing.expectEqual(math.Vec2f{ .x = 3, .y = 3 }, round.transform.scale);
    try std.testing.expectEqual(.ellipse, round.form);
    try std.testing.expectEqual(@as(?f32, null), round.outline);
    try std.testing.expectEqual(circle.color, round.color);
    try std.testing.expect(round.unlit);
}

//! Collider shapes: the authored description, and the world-space form the narrow phase works on.

const std = @import("std");
const math = @import("math");

const Vec2f = math.Vec2f;
const sub = math.Vector.sub;
const dot = math.Vector.dot;

/// A body's shape, in world units, relative to the body's position and rotation.
///
/// Plain data, so it serializes in an authored scene by reflection: it is the `collider` of a `body`
/// component (`BodyDesc`), and the scene file carries it.
///
/// **Its own dimensions, never the art's**: nothing about a sprite's drawn size changes it. An
/// entity's authored scale applies (`scaled`, which `Simulation.addFromDesc` calls), and so does rotation:
/// a box turns with its body.
pub const Collider = struct {
    shape: Shape,
    /// Where the shape's center sits relative to the body, in the body's rotated frame — so an offset
    /// of `(0, 1)` stays "above" the body as it turns.
    offset: Vec2f = .{ .x = 0, .y = 0 },
    /// Mass per unit area. Only a dynamic body has a mass; a static or kinematic one is immovable by
    /// its kind, not by a large number here. Must be positive for a dynamic body.
    density: f32 = 1,
    /// Coulomb friction coefficient. A pair uses the geometric mean of its two, so a zero on either
    /// side makes the contact frictionless — ice stays ice whatever stands on it.
    friction: f32 = 0.6,
    /// Bounciness: 0 stops dead, 1 bounces back at the speed it arrived. A pair uses the larger of
    /// its two, so a ball bounces off any floor. Above 1 adds energy with every bounce; below
    /// `Simulation.restitution_threshold` nothing bounces.
    restitution: f32 = 0,

    /// The shape's area in square world units — what `density` is per.
    pub fn area(self: Collider) f32 {
        return switch (self.shape) {
            .circle => |circle| std.math.pi * circle.radius * circle.radius,
            .box => |box| box.size.x * box.size.y,
        };
    }

    /// This collider on an entity scaled by `scale`, per axis in its own (unrotated) frame. A box scales
    /// per axis; a circle stays a circle, by the larger of the two — a non-uniformly scaled circle
    /// would be an ellipse, which is not a shape here, and the larger axis is the one that keeps it
    /// covering what it scaled. The offset scales *with sign*, so a flipped entity's collider sits on
    /// the mirrored side; the size takes the magnitude, since a negative size is no size.
    pub fn scaled(self: Collider, scale: Vec2f) Collider {
        var result = self;
        result.offset = .{ .x = self.offset.x * scale.x, .y = self.offset.y * scale.y };
        result.shape = switch (self.shape) {
            .circle => |circle| .{ .circle = .{ .radius = circle.radius * @max(@abs(scale.x), @abs(scale.y)) } },
            .box => |box| .{ .box = .{ .size = .{
                .x = box.size.x * @abs(scale.x),
                .y = box.size.y * @abs(scale.y),
            } } },
        };
        return result;
    }

    /// The shape's moment of inertia about its center per unit of mass: `r²/2` for a circle,
    /// `(w² + h²)/12` for a box — how hard it is to turn, in square world units. Times the mass, the
    /// inertia a dynamic body turns against; its center is the body's center of mass.
    pub fn inertiaPerMass(self: Collider) f32 {
        return switch (self.shape) {
            .circle => |circle| circle.radius * circle.radius / 2,
            .box => |box| (box.size.x * box.size.x + box.size.y * box.size.y) / 12,
        };
    }

    /// The farthest the shape reaches from its center: the radius, or half a box's diagonal — how far
    /// a point of it moves as it turns by one radian, at most.
    pub fn maxExtent(self: Collider) f32 {
        return switch (self.shape) {
            .circle => |circle| circle.radius,
            .box => |box| @sqrt(box.size.x * box.size.x + box.size.y * box.size.y) / 2,
        };
    }

    /// Half the shape's smallest width: the radius, or half a box's smaller side. The longest
    /// sub-step `Simulation.moveAndSlide` may take without skipping through something thin.
    pub fn minExtent(self: Collider) f32 {
        return switch (self.shape) {
            .circle => |circle| circle.radius,
            .box => |box| @min(box.size.x, box.size.y) / 2,
        };
    }
};

pub const Shape = union(enum) {
    circle: struct { radius: f32 },
    /// A rectangle turning with its body. Axis-aligned is the special case of a body at rotation 0;
    /// there is no shape that ignores its body's rotation.
    box: struct {
        /// Its width and height, in world units before the entity's scale.
        size: Vec2f,
    },
};

/// A collider placed in the world: what the narrow phase tests. Resolved once per body per query, so
/// the trigonometry is paid once rather than once per pair.
pub const Placed = union(enum) {
    circle: struct { center: Vec2f, radius: f32 },
    box: Box,

    /// A box placed in the world: where it is, which way it turns, how large it is — and its own frame,
    /// where it is axis-aligned, which is where the narrow phase and the casts do their sums.
    pub const Box = struct {
        center: Vec2f,
        /// Unit vectors along the box's local x and y.
        axes: [2]Vec2f,
        half_extents: Vec2f,

        /// A world-space direction or offset in the box's own frame.
        pub fn toLocal(self: Box, v: Vec2f) Vec2f {
            return .{ .x = dot(v, self.axes[0]), .y = dot(v, self.axes[1]) };
        }

        /// A direction or offset in the box's own frame back in world space.
        pub fn toWorld(self: Box, v: Vec2f) Vec2f {
            return .{
                .x = self.axes[0].x * v.x + self.axes[1].x * v.y,
                .y = self.axes[0].y * v.x + self.axes[1].y * v.y,
            };
        }

        /// How far the box reaches from its center along a unit `axis`: half its projection there —
        /// what the separating axis test compares, at rest and over time.
        pub fn reachAlong(self: Box, axis: Vec2f) f32 {
            return self.half_extents.x * @abs(dot(self.axes[0], axis)) + self.half_extents.y * @abs(dot(self.axes[1], axis));
        }

        /// Its corners, counterclockwise from its own `(-x, -y)` — what an outline of it goes through.
        pub fn corners(self: Box) [4]Vec2f {
            const signs = [4][2]f32{ .{ -1, -1 }, .{ 1, -1 }, .{ 1, 1 }, .{ -1, 1 } };
            var result: [4]Vec2f = undefined;
            for (&result, signs) |*corner, sign| {
                const x = self.half_extents.x * sign[0];
                const y = self.half_extents.y * sign[1];
                corner.* = .{
                    .x = self.center.x + self.axes[0].x * x + self.axes[1].x * y,
                    .y = self.center.y + self.axes[0].y * x + self.axes[1].y * y,
                };
            }
            return result;
        }
    };

    /// A point, as a circle of radius zero: what a ray casts as, so it takes the circle's path with no
    /// case of its own.
    pub fn fromPoint(at: Vec2f) Placed {
        return .{ .circle = .{ .center = at, .radius = 0 } };
    }

    pub fn place(collider: Collider, position: Vec2f, rotation: f32) Placed {
        const offset = math.rotate(collider.offset, rotation);
        const center = Vec2f{ .x = position.x + offset.x, .y = position.y + offset.y };
        return switch (collider.shape) {
            .circle => |circle| .{ .circle = .{ .center = center, .radius = circle.radius } },
            .box => |box| .{ .box = .{
                .center = center,
                .axes = .{ math.rotate(.{ .x = 1, .y = 0 }, rotation), math.rotate(.{ .x = 0, .y = 1 }, rotation) },
                .half_extents = .{ .x = box.size.x / 2, .y = box.size.y / 2 },
            } },
        };
    }

    /// The tightest axis-aligned bounds — exact for a circle and an unrotated box.
    pub fn bounds(self: Placed) math.AABB2f {
        switch (self) {
            .circle => |circle| return .{
                .min = .{ .x = circle.center.x - circle.radius, .y = circle.center.y - circle.radius },
                .max = .{ .x = circle.center.x + circle.radius, .y = circle.center.y + circle.radius },
            },
            .box => |box| {
                const half_x = box.reachAlong(.{ .x = 1, .y = 0 });
                const half_y = box.reachAlong(.{ .x = 0, .y = 1 });
                return .{
                    .min = .{ .x = box.center.x - half_x, .y = box.center.y - half_y },
                    .max = .{ .x = box.center.x + half_x, .y = box.center.y + half_y },
                };
            },
        }
    }

    /// The shape's outline as a closed polygon, written into `points` and returned as the part used: a
    /// box's four corners, counterclockwise from its own `(-x, -y)`, or a circle as `points.len` points
    /// evenly round it (at least three). What a debug view draws, so an outline is the shape the narrow
    /// phase tests.
    pub fn outline(self: Placed, points: []Vec2f) []Vec2f {
        switch (self) {
            .box => |box| {
                std.debug.assert(points.len >= 4);
                points[0..4].* = box.corners();
                return points[0..4];
            },
            .circle => |circle| {
                std.debug.assert(points.len >= 3);
                return math.outlineCircle(circle.center, circle.radius, points);
            },
        }
    }

    /// Whether `point` is inside the shape. The boundary counts as inside, so a click exactly on an
    /// edge selects.
    pub fn containsPoint(self: Placed, point: Vec2f) bool {
        switch (self) {
            .circle => |circle| {
                const d = sub(point, circle.center);
                return dot(d, d) <= circle.radius * circle.radius;
            },
            .box => |box| {
                const d = sub(point, box.center);
                return @abs(dot(d, box.axes[0])) <= box.half_extents.x and
                    @abs(dot(d, box.axes[1])) <= box.half_extents.y;
            },
        }
    }
};

test "a scaled box scales per axis, a circle by its larger axis, and an offset mirrors with a flip" {
    const box = Collider{ .shape = .{ .box = .{ .size = .{ .x = 2, .y = 1 } } }, .offset = .{ .x = 0.5, .y = 0.25 } };
    const flipped = box.scaled(.{ .x = 2, .y = -3 });
    try std.testing.expectEqual(Vec2f{ .x = 4, .y = 3 }, flipped.shape.box.size);
    try std.testing.expectEqual(Vec2f{ .x = 1, .y = -0.75 }, flipped.offset);
    try std.testing.expectEqual(box.friction, flipped.friction);

    const circle = Collider{ .shape = .{ .circle = .{ .radius = 1 } } };
    try std.testing.expectEqual(@as(f32, 3), circle.scaled(.{ .x = 2, .y = -3 }).shape.circle.radius);
}

test "a box's outline is its corners, counterclockwise from its own bottom left" {
    const box = Placed.place(.{ .shape = .{ .box = .{ .size = .{ .x = 4, .y = 2 } } } }, .{ .x = 1, .y = 2 }, 0);
    var buffer: [16]Vec2f = undefined;
    const points = box.outline(&buffer);
    try std.testing.expectEqual(@as(usize, 4), points.len);
    try std.testing.expectEqualSlices(Vec2f, &.{ .{ .x = -1, .y = 1 }, .{ .x = 3, .y = 1 }, .{ .x = 3, .y = 3 }, .{ .x = -1, .y = 3 } }, points);
}

test "a circle's outline goes evenly round it on its radius" {
    const circle = Placed.place(.{ .shape = .{ .circle = .{ .radius = 0.5 } } }, .{ .x = -3, .y = 1 }, 0);
    var buffer: [8]Vec2f = undefined;
    const points = circle.outline(&buffer);
    try std.testing.expectEqual(@as(usize, 8), points.len);
    for (points, 0..) |point, index| {
        try std.testing.expectApproxEqAbs(@as(f32, 0.5), std.math.hypot(point.x + 3, point.y - 1), 1e-5);
        const next = points[(index + 1) % points.len];
        // An eighth of the way round each: the chord of a 45° arc of radius 0.5.
        try std.testing.expectApproxEqAbs(@as(f32, 2 * 0.5 * @sin(std.math.pi / 8.0)), std.math.hypot(next.x - point.x, next.y - point.y), 1e-5);
    }
}

test "a box's corners are on its boundary" {
    const collider = Collider{ .shape = .{ .box = .{ .size = .{ .x = 4, .y = 2 } } }, .offset = .{ .x = 0.5, .y = 0 } };
    const placed = Placed.place(collider, .{ .x = 1, .y = -1 }, 0.4);
    for (placed.box.corners()) |corner| {
        // Inside, as the boundary counts, and a hair further out is not: each is a corner, not merely
        // a point within the box.
        try std.testing.expect(placed.containsPoint(corner));
        const outward = Vec2f{ .x = corner.x + (corner.x - placed.box.center.x) * 1e-3, .y = corner.y + (corner.y - placed.box.center.y) * 1e-3 };
        try std.testing.expect(!placed.containsPoint(outward));
    }
}

test "an offset turns with the body" {
    const collider = Collider{ .shape = .{ .circle = .{ .radius = 1 } }, .offset = .{ .x = 0, .y = 2 } };
    // A quarter turn counterclockwise carries "above" to "left".
    const placed = Placed.place(collider, .{ .x = 10, .y = 0 }, std.math.pi / 2.0);
    try std.testing.expectApproxEqAbs(@as(f32, 8), placed.circle.center.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 0), placed.circle.center.y, 1e-5);
}

test "a rotated box's bounds grow to hold its corners" {
    const collider = Collider{ .shape = .{ .box = .{ .size = .{ .x = 2, .y = 2 } } } };
    const bounds = Placed.place(collider, .{ .x = 0, .y = 0 }, std.math.pi / 4.0).bounds();
    // A square of side 2 at 45° reaches sqrt(2) along each axis — and no further, so the bound
    // is tight rather than merely containing.
    try std.testing.expectApproxEqAbs(std.math.sqrt2, bounds.max.x, 1e-5);
    try std.testing.expectApproxEqAbs(-std.math.sqrt2, bounds.min.y, 1e-5);
}

test "point containment respects rotation and counts the boundary" {
    const collider = Collider{ .shape = .{ .box = .{ .size = .{ .x = 4, .y = 1 } } } };
    const flat = Placed.place(collider, .{ .x = 0, .y = 0 }, 0);
    const upright = Placed.place(collider, .{ .x = 0, .y = 0 }, std.math.pi / 2.0);
    try std.testing.expect(flat.containsPoint(.{ .x = 1.5, .y = 0 }));
    try std.testing.expect(!upright.containsPoint(.{ .x = 1.5, .y = 0 }));
    try std.testing.expect(upright.containsPoint(.{ .x = 0, .y = 1.5 }));
    try std.testing.expect(flat.containsPoint(.{ .x = 2, .y = 0.5 }));
}

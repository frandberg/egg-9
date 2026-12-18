//! What the physics tests build their simulations and shapes from: bodies by shape and kind in a simulation of
//! `u32` users, and shapes placed for the narrow phase and the casts.

const shapes = @import("shapes.zig");
const physics2d = @import("physics2d.zig");
const Kind = @import("../physics_parts/kind.zig").Kind;

pub const TestSimulation = physics2d.Simulation(u32);

/// A box body `width` by `height` at `(x, y)`, unturned, its user 0.
pub fn box(x: f32, y: f32, width: f32, height: f32, kind: Kind) TestSimulation.Body {
    return .{
        .collider = .{ .shape = .{ .box = .{ .size = .{ .x = width, .y = height } } } },
        .position = .{ .x = x, .y = y },
        .kind = kind,
        .user = 0,
    };
}

/// A circle body of `radius` at `(x, y)`, its user 0.
pub fn circle(x: f32, y: f32, radius: f32, kind: Kind) TestSimulation.Body {
    return .{
        .collider = .{ .shape = .{ .circle = .{ .radius = radius } } },
        .position = .{ .x = x, .y = y },
        .kind = kind,
        .user = 0,
    };
}

/// `body` carrying `user`: what comes back with its contacts and hits.
pub fn withUser(body: TestSimulation.Body, user: u32) TestSimulation.Body {
    var owned = body;
    owned.user = user;
    return owned;
}

pub fn placedCircle(x: f32, y: f32, radius: f32) shapes.Placed {
    return .place(.{ .shape = .{ .circle = .{ .radius = radius } } }, .{ .x = x, .y = y }, 0);
}

/// A flat-topped hexagon body of `radius` (center to corner) at `(x, y)`, its user 0.
pub fn hexagon(x: f32, y: f32, radius: f32, kind: Kind) TestSimulation.Body {
    return .{
        .collider = .{ .shape = .{ .polygon = .{ .points = shapes.regularPolygon(6, radius, 0) } } },
        .position = .{ .x = x, .y = y },
        .kind = kind,
        .user = 0,
    };
}

/// A polygon of `points` placed at `(x, y)`, turned by `rotation`.
pub fn placedPolygon(x: f32, y: f32, points: []const @import("math").Vec2f, rotation: f32) shapes.Placed {
    return .place(.{ .shape = .{ .polygon = .{ .points = shapes.PolygonPoints.fromSlice(points) catch unreachable } } }, .{ .x = x, .y = y }, rotation);
}

/// A flat-topped hexagon of `radius` (center to corner) placed at `(x, y)`: corners at angles 0, 60, …
pub fn placedHexagon(x: f32, y: f32, radius: f32) shapes.Placed {
    return .place(.{ .shape = .{ .polygon = .{ .points = shapes.regularPolygon(6, radius, 0) } } }, .{ .x = x, .y = y }, 0);
}

/// The corners of a `width` by `height` rectangle about the origin, counterclockwise from its
/// bottom left — a box as a polygon.
pub fn rectangleCorners(width: f32, height: f32) [4]@import("math").Vec2f {
    return .{ .{ .x = -width / 2, .y = -height / 2 }, .{ .x = width / 2, .y = -height / 2 }, .{ .x = width / 2, .y = height / 2 }, .{ .x = -width / 2, .y = height / 2 } };
}

pub fn placedBox(x: f32, y: f32, width: f32, height: f32, rotation: f32) shapes.Placed {
    return .place(.{ .shape = .{ .box = .{ .size = .{ .x = width, .y = height } } } }, .{ .x = x, .y = y }, rotation);
}

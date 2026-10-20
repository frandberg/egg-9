//! What the physics tests build their worlds and shapes from: bodies by shape and kind in a world of
//! `u32` users, and shapes placed for the narrow phase and the casts. One set, where five test files
//! each wrote their own.

const shapes = @import("shapes.zig");
const physics = @import("physics.zig");

pub const TestWorld = physics.World(u32);

/// A box body of half extents `half_x` by `half_y` at `(x, y)`, unturned, its user 0.
pub fn box(x: f32, y: f32, half_x: f32, half_y: f32, kind: physics.Kind) TestWorld.Body {
    return .{
        .collider = .{ .shape = .{ .box = .{ .half_extents = .{ .x = half_x, .y = half_y } } } },
        .position = .{ .x = x, .y = y },
        .kind = kind,
        .user = 0,
    };
}

/// A circle body of `radius` at `(x, y)`, its user 0.
pub fn circle(x: f32, y: f32, radius: f32, kind: physics.Kind) TestWorld.Body {
    return .{
        .collider = .{ .shape = .{ .circle = .{ .radius = radius } } },
        .position = .{ .x = x, .y = y },
        .kind = kind,
        .user = 0,
    };
}

/// `body` carrying `user`: what comes back with its contacts and hits.
pub fn withUser(body: TestWorld.Body, user: u32) TestWorld.Body {
    var owned = body;
    owned.user = user;
    return owned;
}

pub fn placedCircle(x: f32, y: f32, radius: f32) shapes.Placed {
    return .place(.{ .shape = .{ .circle = .{ .radius = radius } } }, .{ .x = x, .y = y }, 0);
}

pub fn placedBox(x: f32, y: f32, half_x: f32, half_y: f32, rotation: f32) shapes.Placed {
    return .place(.{ .shape = .{ .box = .{ .half_extents = .{ .x = half_x, .y = half_y } } } }, .{ .x = x, .y = y }, rotation);
}

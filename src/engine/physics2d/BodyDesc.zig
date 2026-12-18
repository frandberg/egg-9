//! The authored part of a body: everything a level file says about it, and nothing that only exists
//! in play — position, rotation and velocity come from the entity or the step, `user` from the app.
//! An authored entity's `body` component, and `Simulation.addFromDesc` makes it a body. The fields mean
//! what `Simulation(User).Body`'s of the same names do.

// Every field here is also a `Body` field of the same name and type: `addFromDesc` copies them by
// name, and its test fails on one it drops.

const math = @import("math");
const shapes = @import("shapes.zig");
const Layers = @import("../physics_parts/Layers.zig");
const Kind = @import("../physics_parts/kind.zig").Kind;

const Vec2f = math.Vec2f;

const BodyDesc = @This();

collider: shapes.Collider,
/// Who moves it: the level is static, crates dynamic, players and moving platforms kinematic.
kind: Kind = .static,
/// Reported, never pushed: pickups, triggers, hazards.
sensor: bool = false,
/// Blocks only what arrives from its top side.
one_way: bool = false,
layer: Layers = .{ .bits = 1 },
mask: Layers = .all,
gravity_scale: f32 = 1,
linear_damping: f32 = 0,
/// Radians per second, counterclockwise: what `step` turns a kinematic body by — a saw, a turning
/// platform — and the spin a dynamic body starts with. `Simulation.addFromDesc` refuses it on a
/// static body.
angular_velocity: f32 = 0,
angular_damping: f32 = 0,
/// Never turned by contacts, forces or its spin: a character, a crate that must stay upright.
fixed_rotation: bool = false,

/// Where this body's collider is for an entity at `position`, turned by `rotation` and scaled by
/// `entity_scale`: the collider `Simulation.addFromDesc` makes, placed, without a simulation — for anything that
/// must agree with where the body will collide (a debug outline, a spawn-overlap check) without a
/// second copy of the placement rule.
pub fn placeAt(self: BodyDesc, position: Vec2f, rotation: f32, entity_scale: Vec2f) shapes.Placed {
    return shapes.Placed.place(self.collider.scaled(entity_scale), position, rotation);
}

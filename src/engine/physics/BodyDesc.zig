//! The authored part of a body: everything a level file says about it, and nothing that only exists
//! in play — position, rotation and velocity come from the entity or the step, `user` from the caller.
//! An authored entity's `body` component, and `World.addFromDesc` makes it a body.
//!
//! Its own type rather than `World(User).Body` with fields left out, because `Body` is generic over
//! the caller's `User` and an authored component cannot be: the scene file is written before any live
//! handle exists. Every field here is also a `Body` field of the same name and type, which
//! `addFromDesc` relies on and its test pins.
//!
//! **Its own file, apart from `World`** (root `CLAUDE.md`, Structure): it is a component — what a level
//! file holds — where `World` is the system that consumes it, as the renderer's `Sprite` is apart from
//! `Renderer2D`.

const math = @import("math");
const shapes = @import("shapes.zig");
const Layers = @import("Layers.zig");
const Kind = @import("World.zig").Kind;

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

/// Where this body's collider is for an entity at `position`, turned by `rotation` and scaled by
/// `scale`: the collider `World.addFromDesc` makes, placed, without a world — for anything that
/// must agree with where the body will collide (a debug outline, a spawn-overlap check) without a
/// second copy of the placement rule.
pub fn placed(self: BodyDesc, position: Vec2f, rotation: f32, entity_scale: Vec2f) shapes.Placed {
    return shapes.Placed.place(self.collider.scaled(entity_scale), position, rotation);
}

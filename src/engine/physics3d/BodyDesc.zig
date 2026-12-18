//! The authored part of a body in 3D: everything a level file says about it, and nothing that only
//! exists in play — where it is and how fast it moves come from the entity or the step, `user` from the
//! app. An authored entity's `body` component; `Simulation.addFromDesc` makes it a body. The fields mean
//! what `Simulation(User).Body`'s of the same names do.

// Every field here is also a `Body` field of the same name and type: `addFromDesc` copies them by name,
// and its test fails on one it drops.

const std = @import("std");
const math = @import("math");
const asset = @import("asset");
const shapes = @import("shapes.zig");
const Layers = @import("../physics_parts/Layers.zig");
const Kind = @import("../physics_parts/kind.zig").Kind;

const BodyDesc = @This();

collider: shapes.Collider,
/// Who moves it: the level is static, crates dynamic, players and moving platforms kinematic.
kind: Kind = .static,
/// Reported, never pushed: pickups, triggers, hazards.
sensor: bool = false,
layer: Layers = .{ .bits = 1 },
mask: Layers = .all,
gravity_scale: f32 = 1,
linear_damping: f32 = 0,
/// Radians per second about each world axis, its length the speed: what `step` turns a kinematic body
/// by — a turning platform — and the spin a dynamic body starts with. Refused on a static body.
angular_velocity: math.Vec3f = .{ .x = 0, .y = 0, .z = 0 },
angular_damping: f32 = 0,
/// Never turned by contacts, forces or its spin: a character, a crate that must stay upright.
fixed_rotation: bool = false,

pub const CheckError = error{ StaticBodyTurning, MeshBodyMoving, DynamicBodyMassless };

/// What a simulation refuses of a body, whether made from a description or not: a static one that
/// turns (`error.StaticBodyTurning`), a mesh shape on one that moves — a surface has no inside to push
/// (`error.MeshBodyMoving`) — and a dynamic one with no mass, a density of zero or less
/// (`error.DynamicBodyMassless`).
pub fn check(self: BodyDesc) CheckError!void {
    if (self.collider.shape == .mesh and self.kind != .static) return error.MeshBodyMoving;
    if (self.kind == .static and !math.Vector.eql(self.angular_velocity, math.Vec3f{ .x = 0, .y = 0, .z = 0 })) return error.StaticBodyTurning;
    if (self.kind == .dynamic and !(self.collider.density > 0)) return error.DynamicBodyMassless;
}

/// What spawning the body loads: a mesh shape's collision mesh.
pub fn listAssets(self: BodyDesc, allocator: std.mem.Allocator, handles: *std.ArrayList(asset.Handle)) std.mem.Allocator.Error!void {
    switch (self.collider.shape) {
        .mesh => |mesh| try handles.append(allocator, .{ .collision_mesh = mesh.mesh }),
        else => {},
    }
}

/// Where this body's collider is for an entity placed by `placement`: the collider `addFromDesc` makes,
/// placed, without a simulation — for an outline or a check that must agree with where the body will
/// collide. A mesh shape needs its loaded triangles.
pub fn placeAt(self: BodyDesc, placement: math.Transform3D, mesh: ?@import("core").Assets.CollisionMesh) shapes.Placed {
    return shapes.Placed.place(self.collider.scaled(placement.scale), placement.position, placement.rotation, if (mesh) |loaded| .{ .mesh = loaded, .scale = placement.scale } else null);
}

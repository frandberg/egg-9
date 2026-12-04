//! The 3D simulation drawn for seeing what it does: every collider's wire outline, those in a touching
//! contact outlined again, and each touching contact's points with their normal — the way `b` is pushed.
//! Speculative contacts are left out: near misses the step holds apart, not touches. `Simulation.debugDraw`
//! is the call; it draws through a `DebugDrawer`, the interface physics declares, each outline
//! `Placed.outline`.

const std = @import("std");
const math = @import("math");

/// What `Simulation.debugDraw` draws with.
pub const DebugStyle = struct {
    /// Every collider's outline.
    collider: math.Color = .{ .r = 0.3, .g = 1, .b = 0.4, .a = 1 },
    /// A collider in a touching contact, over its plain outline.
    touching: math.Color = .{ .r = 1, .g = 0.3, .b = 0.3, .a = 1 },
    /// Each touching contact's normal, from each of its points.
    normal: math.Color = .{ .r = 1, .g = 0.9, .b = 0.2, .a = 1 },
    /// How long a normal is drawn, in meters.
    normal_length: f32 = 0.3,
    /// How many sides a circle is outlined with.
    circle_sides: u8 = 24,
};

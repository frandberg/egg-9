//! The 3D simulation drawn for seeing what it does: every collider's wire outline, those in a touching
//! contact outlined again, and each touching contact's points with their normal — the way `b` is pushed.
//! Speculative contacts are left out: near misses the step holds apart, not touches. `Simulation.drawDebug`
//! is the call; it draws through a `DebugDrawer`, the interface physics declares, each outline
//! `Placed.outline`.

const std = @import("std");
const math = @import("math");
const Simulation = @import("simulation.zig").Simulation;
const BodyHandle = @import("simulation.zig").BodyHandle;
const shapes = @import("shapes.zig");
const DebugDrawer = @import("DebugDrawer.zig");

const Vector = math.Vector;

/// What `Simulation.drawDebug` draws with.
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

pub fn draw(comptime User: type, simulation: *const Simulation(User), contacts: []const Simulation(User).Contact, drawer: DebugDrawer, style: DebugStyle) DebugDrawer.Error!void {
    var batch: std.ArrayList(shapes.Placed.Segment) = .empty;
    defer batch.deinit(simulation.allocator);
    var entries = simulation.bodies.constIterator();
    while (entries.next()) |entry| try entry.value.body.placed().outline(simulation.allocator, &batch, style.circle_sides);
    try drawer.drawSegments(batch.items, style.collider);
    batch.clearRetainingCapacity();
    var normals: std.ArrayList(shapes.Placed.Segment) = .empty;
    defer normals.deinit(simulation.allocator);
    for (contacts) |contact| {
        if (!contact.isTouching()) continue;
        // A body removed since the step has nothing left to outline.
        for ([2]BodyHandle{ contact.a, contact.b }) |handle| if (simulation.constGet(handle)) |body| {
            try body.placed().outline(simulation.allocator, &batch, style.circle_sides);
        };
        for (contact.points.constSlice()) |point| {
            if (point.depth <= 0) continue;
            try normals.append(simulation.allocator, .{ point.position, Vector.add(point.position, Vector.mulScalar(contact.normal, style.normal_length)) });
        }
    }
    try drawer.drawSegments(batch.items, style.touching);
    try drawer.drawSegments(normals.items, style.normal);
}

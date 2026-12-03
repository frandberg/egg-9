//! The 3D simulation drawn for seeing what it does: every collider's wire outline, those in a touching
//! contact outlined again, and each touching contact's points with their normal — the way `b` is pushed.
//! Speculative contacts are left out: near misses the step holds apart, not touches. `Simulation.debugDraw`
//! is the call; it draws through a `DebugDrawer`, the interface physics declares.

const std = @import("std");
const math = @import("math");
const shapes = @import("shapes.zig");
const DebugDrawer = @import("DebugDrawer.zig");
const contacts_file = @import("mesh/contacts.zig");

const Vec3f = math.Vec3f;
const Vector = math.Vector;
const Segment = DebugDrawer.Segment;

/// What `Simulation.debugDraw` draws with.
pub const DebugStyle = struct {
    /// Every collider's outline.
    collider: math.Color = .{ .r = 0.3, .g = 1, .b = 0.4, .a = 1 },
    /// A collider in a touching contact, over its plain outline.
    touching: math.Color = .{ .r = 1, .g = 0.3, .b = 0.3, .a = 1 },
    /// Each touching contact's normal, from each of its points.
    normal: math.Color = .{ .r = 1, .g = 0.9, .b = 0.2, .a = 1 },
    /// How long a normal is drawn, in metres.
    normal_length: f32 = 0.3,
    /// How many sides a circle is outlined with.
    circle_sides: u8 = 24,
};

/// What an outline is gathered into before it is drawn in one batch.
pub const Batch = std.ArrayList(Segment);

/// `placed`'s wire outline appended to `batch`: a sphere's three great circles; a capsule's rings at its
/// ends, the four lines between them and its caps' arcs; a box's twelve edges; a mesh's triangles' edges.
pub fn appendOutline(allocator: std.mem.Allocator, batch: *Batch, placed: shapes.Placed, sides: u8) std.mem.Allocator.Error!void {
    switch (placed) {
        .sphere => |sphere| {
            const axes = [3]Vec3f{ .{ .x = 1, .y = 0, .z = 0 }, .{ .x = 0, .y = 1, .z = 0 }, .{ .x = 0, .y = 0, .z = 1 } };
            for (0..3) |at| try appendArc(allocator, batch, sphere.center, axes[at], axes[(at + 1) % 3], sphere.radius, 0, std.math.tau, sides);
        },
        .capsule => |capsule| {
            const along = Vector.sub(capsule.b, capsule.a);
            const axis = if (Vector.length(along) > 1e-6) Vector.normalize(along) else Vec3f{ .x = 0, .y = 1, .z = 0 };
            const first = perpendicular(axis);
            const second = Vector.cross3(axis, first);
            try appendArc(allocator, batch, capsule.a, first, second, capsule.radius, 0, std.math.tau, sides);
            try appendArc(allocator, batch, capsule.b, first, second, capsule.radius, 0, std.math.tau, sides);
            for ([4]Vec3f{ first, second, Vector.mulScalar(first, -1), Vector.mulScalar(second, -1) }) |side| {
                const offset = Vector.mulScalar(side, capsule.radius);
                try batch.append(allocator, .{ Vector.add(capsule.a, offset), Vector.add(capsule.b, offset) });
            }
            // Each cap: two half circles over its end, in the two planes through the axis.
            for ([2]Vec3f{ first, second }) |across| {
                try appendArc(allocator, batch, capsule.b, across, axis, capsule.radius, 0, std.math.pi, sides / 2);
                try appendArc(allocator, batch, capsule.a, across, Vector.mulScalar(axis, -1), capsule.radius, 0, std.math.pi, sides / 2);
            }
        },
        .box => |box| {
            const corners = box.corners();
            // Corners by their bits: an edge joins two that differ in one bit.
            for (0..8) |from| for (0..3) |bit| {
                const to = from | (@as(usize, 1) << @intCast(bit));
                if (to != from) try batch.append(allocator, .{ corners[from], corners[to] });
            };
        },
        .mesh => |mesh| for (0..mesh.mesh.parts.triangles.len) |index| {
            const triangle = contacts_file.placeTriangle(mesh, @intCast(index));
            for (0..3) |edge| try batch.append(allocator, .{ triangle.corners[edge], triangle.corners[(edge + 1) % 3] });
        },
    }
}

/// A direction square to `axis`, unit length.
fn perpendicular(axis: Vec3f) Vec3f {
    const other: Vec3f = if (@abs(axis.x) < 0.9) .{ .x = 1, .y = 0, .z = 0 } else .{ .x = 0, .y = 1, .z = 0 };
    return Vector.normalize(Vector.cross3(axis, other));
}

/// The arc round `center` of `radius` in the plane of the unit `first` and `second`, square to each
/// other, from angle `start` to `end` — 0 along `first`, a quarter along `second` — in `sides` segments.
fn appendArc(allocator: std.mem.Allocator, batch: *Batch, center: Vec3f, first: Vec3f, second: Vec3f, radius: f32, start: f32, end: f32, sides: u8) !void {
    const count = @max(sides, 2);
    var previous = pointOn(center, first, second, radius, start);
    for (1..count + 1) |at| {
        const angle = start + (end - start) * @as(f32, @floatFromInt(at)) / @as(f32, @floatFromInt(count));
        const next = pointOn(center, first, second, radius, angle);
        try batch.append(allocator, .{ previous, next });
        previous = next;
    }
}

fn pointOn(center: Vec3f, first: Vec3f, second: Vec3f, radius: f32, angle: f32) Vec3f {
    return Vector.add(center, Vector.add(Vector.mulScalar(first, radius * @cos(angle)), Vector.mulScalar(second, radius * @sin(angle))));
}

const testing = std.testing;
const closest = @import("narrow/closest.zig");

/// How far `point` is from `placed`'s surface.
fn measureOffSurface(placed: shapes.Placed, point: Vec3f) f32 {
    return switch (placed) {
        .sphere => |sphere| @abs(Vector.length(Vector.sub(point, sphere.center)) - sphere.radius),
        .capsule => |capsule| @abs(Vector.length(Vector.sub(point, closest.closestOnSegment(point, capsule.a, capsule.b).point)) - capsule.radius),
        .box => |box| blk: {
            // On a box's surface: inside or on it, with some axis at its half extent.
            const local = Vector.sub(point, box.center);
            const halves = [3]f32{ box.half_extents.x, box.half_extents.y, box.half_extents.z };
            var nearest = std.math.inf(f32);
            for (0..3) |axis| nearest = @min(nearest, @abs(@abs(Vector.dot(local, box.axes[axis])) - halves[axis]));
            break :blk nearest + Vector.length(Vector.sub(closest.closestOnBox(point, box), point));
        },
        .mesh => unreachable,
    };
}

test "every outline's segments lie on their shape's surface, a box's being its twelve edges" {
    const turn = math.Quat.fromAxisAngle(.{ .x = 1, .y = 2, .z = 0.5 }, 0.9);
    const colliders = [_]shapes.Collider{
        .{ .shape = .{ .sphere = .{ .radius = 0.7 } } },
        .{ .shape = .{ .capsule = .{ .radius = 0.3, .half_height = 0.8 } } },
        .{ .shape = .{ .box = .{ .size = .{ .x = 1, .y = 2, .z = 0.5 } } } },
    };
    for (colliders) |collider| {
        const placed = shapes.Placed.place(collider, .{ .x = 3, .y = -1, .z = 2 }, turn, null);
        var batch: Batch = .empty;
        defer batch.deinit(testing.allocator);
        try appendOutline(testing.allocator, &batch, placed, 24);
        try testing.expect(batch.items.len > 0);
        for (batch.items) |segment| for (segment) |point| try testing.expect(measureOffSurface(placed, point) < 1e-4);
        if (placed == .box) {
            try testing.expectEqual(@as(usize, 12), batch.items.len);
            // Each edge as long as the box is along one of its axes.
            for (batch.items) |segment| {
                const length = Vector.length(Vector.sub(segment[1], segment[0]));
                try testing.expect(@abs(length - 1) < 1e-4 or @abs(length - 2) < 1e-4 or @abs(length - 0.5) < 1e-4);
            }
        }
    }
}

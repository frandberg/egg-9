//! A face clipped by another's sides: where a polyhedron's face rests on another's, the incident face
//! cut down to what lies over the reference face — Sutherland and Hodgman's clipping, each vertex keeping
//! the features it was made of, so a contact there has an id that holds while they touch the same way.

const std = @import("std");
const math = @import("math");
const utils = @import("utils");

const Vec3f = math.Vec3f;
const Vector = math.Vector;

/// A vertex of a polygon being clipped: where it is, which features made it, and which edge leaves it
/// for the next vertex.
pub const Vertex = struct {
    point: Vec3f,
    /// An incident corner `i` is `0x10 | i`; where edge `e` crossed side `s`, `0x100 | e << 4 | s`.
    id: u32,
    /// An incident edge `i` is `i`; a reference side `s` is `4 + s`.
    edge: u32,
};

/// A face clipped by up to four sides gains at most one vertex for each.
pub const Polygon = utils.BoundedArray(Vertex, 8);

/// A face of up to four corners in order round it, each edge from a corner to the next.
pub fn fromCorners(corners: []const Vec3f) Polygon {
    var polygon: Polygon = .{};
    for (corners, 0..) |corner, at| polygon.append(.{ .point = corner, .id = 0x10 | @as(u32, @intCast(at)), .edge = @intCast(at) }) catch unreachable;
    return polygon;
}

/// `polygon` cut to where `dot(normal, point) <= offset`, the side's index `side` naming what it cuts.
pub fn clip(polygon: Polygon, normal: Vec3f, offset: f32, side: u32) Polygon {
    var kept: Polygon = .{};
    const vertices = polygon.constSlice();
    if (vertices.len == 0) return kept;
    for (vertices, 0..) |current, at| {
        const next = vertices[(at + 1) % vertices.len];
        const current_side = Vector.dot(normal, current.point) - offset;
        const next_side = Vector.dot(normal, next.point) - offset;
        const current_in = current_side <= 0;
        const next_in = next_side <= 0;
        if (current_in != next_in) {
            const t = current_side / (current_side - next_side);
            const crossing: Vertex = .{
                .point = Vector.add(current.point, Vector.mulScalar(Vector.sub(next.point, current.point), t)),
                .id = 0x100 | current.edge << 4 | side,
                // Leaving the side, the polygon runs on along the side's line; entering, along its edge.
                .edge = if (current_in) 4 + side else current.edge,
            };
            kept.append(crossing) catch return kept;
        }
        if (next_in) kept.append(next) catch return kept;
    }
    return kept;
}

const testing = std.testing;

test "a square cut by a side keeps what is inside, each new corner named by the edge and the side" {
    const square = fromCorners(&.{ .{ .x = 0, .y = 0, .z = 0 }, .{ .x = 2, .y = 0, .z = 0 }, .{ .x = 2, .y = 2, .z = 0 }, .{ .x = 0, .y = 2, .z = 0 } });
    // Keep x <= 1.
    const cut = clip(square, .{ .x = 1, .y = 0, .z = 0 }, 1, 0);
    try testing.expectEqual(@as(usize, 4), cut.len);
    var xs: f32 = 0;
    for (cut.constSlice()) |vertex| {
        try testing.expect(vertex.point.x <= 1);
        xs += vertex.point.x;
    }
    // Two corners at x = 0 kept, two made at x = 1.
    try testing.expectEqual(@as(f32, 2), xs);
    // The new corners: edge 0 (bottom) and edge 2 (top) crossing side 0.
    var made: [2]u32 = undefined;
    var count: usize = 0;
    for (cut.constSlice()) |vertex| if (vertex.id & 0x100 != 0) {
        made[count] = vertex.id;
        count += 1;
    };
    try testing.expectEqual(@as(usize, 2), count);
    std.mem.sort(u32, &made, {}, std.sort.asc(u32));
    try testing.expectEqual([2]u32{ 0x100 | 0 << 4 | 0, 0x100 | 2 << 4 | 0 }, made);
    // Wholly outside, nothing.
    try testing.expectEqual(@as(usize, 0), clip(square, .{ .x = 1, .y = 0, .z = 0 }, -1, 0).len);
}

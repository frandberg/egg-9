//! A grid of cells placed in the world — a tilemap's, a board's, an inventory's: cell `(x, y)` is
//! column `x` of row `y`, **rows counting down** as a file's lines do, with cell centres on whole
//! numbers. Its placement moves, turns and stretches it like anything else, so a moved, turned, scaled
//! or mirrored grid answers the same questions.
//!
//! **Maths, below every system that has a grid.** A tilemap is drawn by the renderer and collided by
//! physics, and an applet asks it for the tile under the player; each of them places cells, so where a
//! cell is is answered here, once, rather than by one of them for the others.

const Vector = @import("Vector.zig");
const Transform = @import("Transform.zig");
const std = @import("std");

const Vec2f = Vector.Vec(2, f32);
const Transform2D = Transform.Transform2D;

const Grid = @This();

/// Where cell (0, 0)'s centre is, and how the grid is turned and stretched — an entity's transform.
placement: Transform2D,
/// The side of a cell in the placement's own units, before its scale.
pitch: f32 = 1,

pub const Cell = struct { x: u32, y: u32 };

/// The placement with a cell as one unit of it.
fn cellSpace(self: Grid) Transform2D {
    var space = self.placement;
    space.scale = .{ .x = self.placement.scale.x * self.pitch, .y = self.placement.scale.y * self.pitch };
    return space;
}

/// Where a point given in cells lands in the world: `(x, y)` fractional, cell centres on whole numbers,
/// row 0 at the top.
pub fn cellToWorld(self: Grid, x: f32, y: f32) Vec2f {
    return self.cellSpace().apply(.{ .x = x, .y = -y });
}

/// Where a world point lands in cells, fractional: `cellToWorld` inverted. Rounded, it is the cell
/// under the point (`cellAt`).
pub fn worldToCell(self: Grid, point: Vec2f) Vec2f {
    const local = self.cellSpace().applyInverse(point);
    return .{ .x = local.x, .y = -local.y };
}

/// The cell under a world point, or `null` outside a grid of `width` × `height` cells.
pub fn cellAt(self: Grid, point: Vec2f, width: u32, height: u32) ?Cell {
    const cell = self.worldToCell(point);
    const x = @round(cell.x);
    const y = @round(cell.y);
    if (!(x >= 0 and y >= 0 and x < @as(f32, @floatFromInt(width)) and y < @as(f32, @floatFromInt(height)))) return null;
    return .{ .x = @intFromFloat(x), .y = @intFromFloat(y) };
}

/// The rectangle `width` × `height` cells cover, as the transform of a unit quad, at the placement's
/// depth: the grid's extent — a level's bounds, a camera's limits, an outline or a pick of it as one
/// thing.
pub fn bounds(self: Grid, width: u32, height: u32) Transform2D {
    const w: f32 = @floatFromInt(width);
    const h: f32 = @floatFromInt(height);
    const centre = self.cellToWorld((w - 1) / 2, (h - 1) / 2);
    const space = self.cellSpace();
    return .{
        .translation = .{ .x = centre.x, .y = centre.y, .z = self.placement.translation.z },
        .rotation = self.placement.rotation,
        .scale = .{ .x = w * space.scale.x, .y = h * space.scale.y },
    };
}

test "rows count down and a cell is a pitch wide" {
    const grid = Grid{ .placement = .identity, .pitch = 2 };
    try std.testing.expectEqual(Vec2f{ .x = 2, .y = -2 }, grid.cellToWorld(1, 1));
    try std.testing.expectEqual(Vec2f{ .x = 6, .y = 0 }, grid.cellToWorld(3, 0));
}

test "a stretched grid spreads its cells with the stretch" {
    const grid = Grid{ .placement = .{ .translation = .{ .x = 0, .y = 0, .z = 0 }, .scale = .{ .x = 2, .y = 3 }, .rotation = 0 } };
    try std.testing.expectEqual(Vec2f{ .x = 2, .y = -3 }, grid.cellToWorld(1, 1));
}

test "a world point maps back to its cell under a moved, turned, stretched and mirrored grid" {
    const grid = Grid{
        .placement = .{ .translation = .{ .x = 3, .y = -2, .z = 0 }, .rotation = 0.7, .scale = .{ .x = -1.5, .y = 2 } },
        .pitch = 0.5,
    };
    const point = grid.cellToWorld(4, 2);
    const back = grid.worldToCell(point);
    try std.testing.expectApproxEqAbs(@as(f32, 4), back.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 2), back.y, 1e-4);

    const cell = grid.cellAt(point, 5, 3).?;
    try std.testing.expectEqual(@as(u32, 4), cell.x);
    try std.testing.expectEqual(@as(u32, 2), cell.y);
    try std.testing.expectEqual(null, grid.cellAt(grid.cellToWorld(5, 0), 5, 3));
}

test "a grid's bounds are its outer cells' outer corners" {
    const grid = Grid{
        .placement = .{ .translation = .{ .x = 1, .y = 1, .z = 0.3 }, .rotation = 0.4, .scale = .{ .x = 2, .y = 1 } },
        .pitch = 0.5,
    };
    const extent = grid.bounds(3, 2);
    try std.testing.expectEqual(@as(f32, 0.3), extent.translation.z);
    // The unit quad's corners, from bottom-left anticlockwise, against the corners of cells (0, 1),
    // (2, 1), (2, 0) and (0, 0): rows count down, so the bottom row is row 1.
    const expected = [4]Vec2f{
        grid.cellToWorld(-0.5, 1.5),
        grid.cellToWorld(2.5, 1.5),
        grid.cellToWorld(2.5, -0.5),
        grid.cellToWorld(-0.5, -0.5),
    };
    for (extent.corners(), expected) |corner, want| {
        try std.testing.expectApproxEqAbs(want.x, corner.x, 1e-5);
        try std.testing.expectApproxEqAbs(want.y, corner.y, 1e-5);
    }
}

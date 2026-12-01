//! What physics draws its debug view through (`Simulation.debugDraw`): outlines and arrows in the
//! world, in world units. Physics declares it and names no renderer; whoever owns both fills it — a
//! world with its renderer's lines (`World2D.drawDebug`).

const math = @import("math");

const DebugDrawer = @This();

ctx: *anyopaque,
vtab: *const VTab,

pub const Error = error{OutOfMemory};

pub const VTab = struct {
    drawPolyline: *const fn (ctx: *anyopaque, points: []const math.Vec2f, closed: bool, color: math.Color) Error!void,
    drawArrow: *const fn (ctx: *anyopaque, from: math.Vec2f, to: math.Vec2f, color: math.Color) Error!void,
};

/// Lines through `points` in order, back to the first when `closed`: a collider's outline.
pub fn drawPolyline(self: DebugDrawer, points: []const math.Vec2f, closed: bool, color: math.Color) Error!void {
    return self.vtab.drawPolyline(self.ctx, points, closed, color);
}

/// A line from `from` to `to` with a head at `to`: a contact's normal.
pub fn drawArrow(self: DebugDrawer, from: math.Vec2f, to: math.Vec2f, color: math.Color) Error!void {
    return self.vtab.drawArrow(self.ctx, from, to, color);
}

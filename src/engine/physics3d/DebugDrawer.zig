//! What physics draws its 3D debug view through (`Simulation.debugDraw`): line segments in the world, in
//! metres, a colour a batch. Physics declares it and names no renderer; whoever owns both fills it — a
//! world with its renderer's lines (`World3D.drawDebug`). Batched, so the indirect call is paid once per
//! outline, not once per edge.

const math = @import("math");

const DebugDrawer = @This();

ctx: *anyopaque,
vtab: *const VTab,

pub const Error = error{OutOfMemory};

/// A line from its first point to its second.
pub const Segment = @import("shapes.zig").Placed.Segment;

pub const VTab = struct {
    drawSegments: *const fn (ctx: *anyopaque, segments: []const Segment, color: math.Color) Error!void,
};

/// Each of `segments`, in `color`.
pub fn drawSegments(self: DebugDrawer, segments: []const Segment, color: math.Color) Error!void {
    return self.vtab.drawSegments(self.ctx, segments, color);
}

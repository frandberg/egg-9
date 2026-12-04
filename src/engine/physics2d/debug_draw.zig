//! The physics simulation drawn for seeing what it does: every collider outlined, those in a touching
//! contact outlined again, and each touching contact's normal as an arrow from `b`'s position — the way
//! `b` is pushed. Speculative contacts are left out: they are near misses the solver held apart, not
//! touches. `Simulation.drawDebug` is the call.
//!
//! It draws through a `DebugDrawer`, the interface physics declares, which whoever owns a renderer
//! fills — so physics names no renderer (`src/engine/CLAUDE.md`).

const std = @import("std");
const math = @import("math");
const Simulation = @import("simulation.zig").Simulation;
const BodyHandle = @import("simulation.zig").BodyHandle;
const shapes = @import("shapes.zig");
const DebugDrawer = @import("DebugDrawer.zig");

const Vec2f = math.Vec2f;

/// What `Simulation.drawDebug` draws with.
pub const DebugStyle = struct {
    /// Every collider's outline.
    collider: math.Color = .{ .r = 0.3, .g = 1, .b = 0.4, .a = 1 },
    /// A collider in a touching contact, over its plain outline.
    touching: math.Color = .{ .r = 1, .g = 0.3, .b = 0.3, .a = 1 },
    /// Each touching contact's normal.
    normal: math.Color = .{ .r = 1, .g = 0.9, .b = 0.2, .a = 1 },
    /// World units an arrow for a normal is long.
    normal_length: f32 = 0.8,
    /// How many sides a circle is outlined with.
    circle_sides: u8 = 24,
};

pub fn draw(comptime User: type, simulation: *const Simulation(User), contacts: []const Simulation(User).Contact, drawer: DebugDrawer, style: DebugStyle) DebugDrawer.Error!void {
    var buffer: [256]Vec2f = undefined;
    const sides = @max(3, @min(style.circle_sides, buffer.len));
    var bodies = simulation.iterator();
    while (bodies.next()) |entry| try outline(entry.value.placed(), buffer[0..sides], drawer, style.collider);
    for (contacts) |contact| {
        if (!contact.isTouching()) continue;
        // A body removed since the step — a coin collected — has nothing left to outline.
        for ([_]BodyHandle{ contact.a, contact.b }) |handle| {
            if (simulation.constGet(handle)) |body| try outline(body.placed(), buffer[0..sides], drawer, style.touching);
        }
        // At each point where they meet, along the normal from `a` toward `b`.
        for (contact.points.constSlice()) |point| {
            const tip = Vec2f{ .x = point.position.x + contact.normal.x * style.normal_length, .y = point.position.y + contact.normal.y * style.normal_length };
            try drawer.drawArrow(point.position, tip, style.normal);
        }
    }
}

fn outline(placed: shapes.Placed, buffer: []Vec2f, drawer: DebugDrawer, color: math.Color) DebugDrawer.Error!void {
    try drawer.drawPolyline(placed.outline(buffer), true, color);
}

/// A drawer that keeps what it was asked to draw.
const Recorder = struct {
    outlines: std.ArrayList(struct { corners: usize, closed: bool, color: math.Color }) = .empty,
    arrows: std.ArrayList(struct { from: Vec2f, to: Vec2f }) = .empty,

    fn deinit(self: *Recorder) void {
        self.outlines.deinit(std.testing.allocator);
        self.arrows.deinit(std.testing.allocator);
    }

    fn drawer(self: *Recorder) DebugDrawer {
        return .{ .ctx = self, .vtab = &.{ .drawPolyline = drawPolyline, .drawArrow = drawArrow } };
    }

    fn drawPolyline(ctx: *anyopaque, points: []const Vec2f, closed: bool, color: math.Color) DebugDrawer.Error!void {
        const self: *Recorder = @ptrCast(@alignCast(ctx));
        try self.outlines.append(std.testing.allocator, .{ .corners = points.len, .closed = closed, .color = color });
    }

    fn drawArrow(ctx: *anyopaque, from: Vec2f, to: Vec2f, _: math.Color) DebugDrawer.Error!void {
        const self: *Recorder = @ptrCast(@alignCast(ctx));
        try self.arrows.append(std.testing.allocator, .{ .from = from, .to = to });
    }
};

test "every collider is outlined, a touching pair again, and its normal drawn at each point they meet" {
    const TestSimulation = Simulation(u32);
    var simulation = TestSimulation.init(std.testing.allocator);
    defer simulation.deinit();
    const box = shapes.Collider{ .shape = .{ .box = .{ .size = .{ .x = 2, .y = 2 } } } };
    _ = try simulation.add(.{ .collider = box, .position = .{ .x = 0, .y = 0 }, .user = 1 });
    _ = try simulation.add(.{ .collider = box, .position = .{ .x = 1.5, .y = 0 }, .user = 2 });
    _ = try simulation.add(.{ .collider = box, .position = .{ .x = 10, .y = 0 }, .user = 3 }); // touches nothing
    const contacts = try simulation.findContacts();
    try std.testing.expectEqual(@as(usize, 1), contacts.len);

    var recorder: Recorder = .{};
    defer recorder.deinit();
    const style = DebugStyle{};
    try draw(u32, &simulation, contacts, recorder.drawer(), style);

    // Three outlines in the collider's color, then the touching pair's two again in its own.
    try std.testing.expectEqual(@as(usize, 5), recorder.outlines.items.len);
    for (recorder.outlines.items[0..3]) |drawn| try std.testing.expectEqual(style.collider, drawn.color);
    for (recorder.outlines.items[3..]) |drawn| try std.testing.expectEqual(style.touching, drawn.color);
    for (recorder.outlines.items) |drawn| {
        try std.testing.expectEqual(@as(usize, 4), drawn.corners);
        try std.testing.expect(drawn.closed);
    }
    // The boxes meet face to face, 0.5 deep, so at the two ends of the overlap: midway between the
    // faces at x = 0.5 and 1, at y = -1 and 1. Each arrow points along the normal from `a` to `b`: +x.
    try std.testing.expectEqual(@as(usize, 2), recorder.arrows.items.len);
    for (recorder.arrows.items, [_]f32{ -1, 1 }) |arrow, y| {
        try std.testing.expectApproxEqAbs(@as(f32, 0.75), arrow.from.x, 1e-6);
        try std.testing.expectApproxEqAbs(y, arrow.from.y, 1e-6);
        try std.testing.expectApproxEqAbs(0.75 + style.normal_length, arrow.to.x, 1e-6);
        try std.testing.expectApproxEqAbs(y, arrow.to.y, 1e-6);
    }
}

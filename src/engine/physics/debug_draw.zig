//! The physics world drawn for seeing what it does: every collider outlined, those in a touching
//! contact outlined again, and each touching contact's normal as an arrow from `b`'s position — the way
//! `b` is pushed. Speculative contacts are left out: they are near misses the solver held apart, not
//! touches. `World.debugDraw` is the call.
//!
//! **Physics' own view, drawn through an interface it declares** (root `CLAUDE.md`, Structure:
//! subsystems do not import sideways). What to draw — the shapes the narrow phase tests, the contacts
//! the step returned — is physics' knowledge; how to draw a line is a renderer's. So the view is here
//! and takes a `drawer`, anything with:
//!
//! ```zig
//! fn polyline(drawer, points: []const math.Vec2f, closed: bool, color: math.Color) !void
//! fn arrow(drawer, from: math.Vec2f, to: math.Vec2f, color: math.Color) !void
//! ```
//!
//! which `renderer2d.Renderer2D.Lines` is. Box2D draws its debug view the same way (`b2DebugDraw`). It
//! was `engine.debug_draw`, loose at the engine's root and importing both systems.

const std = @import("std");
const math = @import("math");
const World = @import("World.zig").World;
const BodyHandle = @import("World.zig").BodyHandle;
const shapes = @import("shapes.zig");

const Vec2f = math.Vec2f;

/// What `World.debugDraw` draws with.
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

pub fn draw(comptime User: type, world: *const World(User), contacts: []const World(User).Contact, drawer: anytype, style: DebugStyle) !void {
    var buffer: [256]Vec2f = undefined;
    const sides = @max(3, @min(style.circle_sides, buffer.len));
    var bodies = world.iterator();
    while (bodies.next()) |entry| try outline(entry.value.*, buffer[0..sides], drawer, style.collider);
    for (contacts) |contact| {
        if (!contact.touching()) continue;
        // A body removed since the step — a coin collected — has nothing left to outline.
        for ([_]BodyHandle{ contact.a, contact.b }) |handle| {
            if (world.get(handle)) |body| try outline(body.*, buffer[0..sides], drawer, style.touching);
        }
        const b = world.get(contact.b) orelse continue;
        const tip = Vec2f{ .x = b.position.x + contact.normal.x * style.normal_length, .y = b.position.y + contact.normal.y * style.normal_length };
        try drawer.arrow(b.position, tip, style.normal);
    }
}

fn outline(body: anytype, buffer: []Vec2f, drawer: anytype, color: math.Color) !void {
    const placed = shapes.Placed.place(body.collider, body.position, body.rotation);
    try drawer.polyline(placed.outline(buffer), true, color);
}

/// A drawer that keeps what it was asked to draw.
const Recorder = struct {
    outlines: std.ArrayList(struct { corners: usize, closed: bool, color: math.Color }) = .empty,
    arrows: std.ArrayList(struct { from: Vec2f, to: Vec2f }) = .empty,

    fn deinit(self: *Recorder) void {
        self.outlines.deinit(std.testing.allocator);
        self.arrows.deinit(std.testing.allocator);
    }

    pub fn polyline(self: *Recorder, points: []const Vec2f, closed: bool, color: math.Color) !void {
        try self.outlines.append(std.testing.allocator, .{ .corners = points.len, .closed = closed, .color = color });
    }

    pub fn arrow(self: *Recorder, from: Vec2f, to: Vec2f, _: math.Color) !void {
        try self.arrows.append(std.testing.allocator, .{ .from = from, .to = to });
    }
};

test "every collider is outlined, a touching pair again, and its normal drawn from b" {
    const TestWorld = World(u32);
    var world = TestWorld.init(std.testing.allocator);
    defer world.deinit();
    const box = shapes.Collider{ .shape = .{ .box = .{ .half_extents = .{ .x = 1, .y = 1 } } } };
    _ = try world.add(.{ .collider = box, .position = .{ .x = 0, .y = 0 }, .user = 1 });
    _ = try world.add(.{ .collider = box, .position = .{ .x = 1.5, .y = 0 }, .user = 2 });
    _ = try world.add(.{ .collider = box, .position = .{ .x = 10, .y = 0 }, .user = 3 }); // touches nothing
    const contacts = try world.findContacts();
    try std.testing.expectEqual(@as(usize, 1), contacts.len);

    var recorder: Recorder = .{};
    defer recorder.deinit();
    const style = DebugStyle{};
    try draw(u32, &world, contacts, &recorder, style);

    // Three outlines in the collider's colour, then the touching pair's two again in its own.
    try std.testing.expectEqual(@as(usize, 5), recorder.outlines.items.len);
    for (recorder.outlines.items[0..3]) |drawn| try std.testing.expectEqual(style.collider, drawn.color);
    for (recorder.outlines.items[3..]) |drawn| try std.testing.expectEqual(style.touching, drawn.color);
    for (recorder.outlines.items) |drawn| {
        try std.testing.expectEqual(@as(usize, 4), drawn.corners);
        try std.testing.expect(drawn.closed);
    }
    // From `b`, the second box, along the normal from `a` toward `b`: +x.
    try std.testing.expectEqual(@as(usize, 1), recorder.arrows.items.len);
    const arrow = recorder.arrows.items[0];
    try std.testing.expectEqual(Vec2f{ .x = 1.5, .y = 0 }, arrow.from);
    try std.testing.expectApproxEqAbs(1.5 + style.normal_length, arrow.to.x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0), arrow.to.y, 1e-6);
}

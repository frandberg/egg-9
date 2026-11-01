//! The renderer's shapes: each a `Shape` placed by its entity, in a group, reached by a handle
//! (`Renderer2D.addShape`). Kept ready to draw: its quads made when it is added or moves, so a frame
//! only copies them.

const std = @import("std");
const math = @import("math");
const utils = @import("utils");

const Renderer2D = @import("../Renderer2D.zig");
const SpritePass = @import("../SpritePass.zig");
const screen = @import("../screen/screen.zig");
const Shape = @import("Shape.zig");
const quads = @import("quads.zig");

const ShapeSet = @This();

/// A shape's identity in the renderer.
pub const Handle = utils.SlotHandle(.shape);

const Entry = struct {
    group: Renderer2D.Group,
    visible: bool = true,
    shape: Shape,
    space: screen.Space,
    /// Where its entity is, as it was handed over: in the world, or in points from its anchor.
    placement: math.Mat4f,
    /// Its quads where it is — one, or an outline's four.
    placed: [quads.max_quads]SpritePass.Placed = undefined,
    count: u8 = 0,
};

entries: utils.SlotMap(.shape, Entry),

pub fn init(allocator: std.mem.Allocator) ShapeSet {
    return .{ .entries = .init(allocator) };
}

pub fn deinit(self: *ShapeSet) void {
    self.entries.deinit();
}

/// `shape` added to `group` at `placement`.
pub fn add(self: *ShapeSet, group: Renderer2D.Group, shape: Shape, placement: math.Mat4f, space: screen.Space) std.mem.Allocator.Error!Handle {
    var entry: Entry = .{ .group = group, .shape = shape, .space = space, .placement = placement };
    place(&entry);
    return self.entries.create(entry);
}

/// A stale handle is logged and ignored: this is a cleanup path.
pub fn remove(self: *ShapeSet, handle: Handle) void {
    self.entries.destroy(handle);
}

/// Every shape of `group` removed.
pub fn removeGroup(self: *ShapeSet, group: Renderer2D.Group) void {
    var it = self.entries.iterator();
    while (it.next()) |entry| if (entry.value.group.eql(group)) self.entries.destroy(entry.handle);
}

/// Where the shape is, as last handed over; `null` once it is removed.
pub fn transform(self: *const ShapeSet, handle: Handle) ?math.Mat4f {
    return (self.entries.get(handle) orelse return null).placement;
}

/// The shape moved, turned or scaled to `placement`. Nothing for a removed one.
pub fn setTransform(self: *ShapeSet, handle: Handle, placement: math.Mat4f) void {
    const entry = self.entries.get(handle) orelse return;
    entry.placement = placement;
    place(entry);
}

/// The shape drawn or not. Nothing for a removed one.
pub fn setVisible(self: *ShapeSet, handle: Handle, visible: bool) void {
    (self.entries.get(handle) orelse return).visible = visible;
}

/// `group`'s visible shapes handed to the passes for their next frame — the world's to `world`, the
/// screen layer's to `screen_pass`, placed on `view` — in the order they were added.
pub fn draw(self: *const ShapeSet, group: Renderer2D.Group, world: *SpritePass, screen_pass: *SpritePass, view: screen.View) std.mem.Allocator.Error!void {
    var it = self.entries.constIterator();
    while (it.next()) |entry| {
        const shape = entry.value;
        if (!shape.visible or !shape.group.eql(group)) continue;
        const placed = shape.placed[0..shape.count];
        switch (shape.space) {
            .world => for (placed) |quad| try world.drawPlaced(quad),
            .screen => |anchor| {
                const on_view = screen.computeAffine(anchor, view);
                for (placed) |quad| try screen_pass.drawPlaced(quad.placeBy(on_view));
            },
        }
    }
}

fn place(entry: *Entry) void {
    // A circle stays round however its entity is scaled, so its quads are made from the placement's
    // turn and scale (`Shape.placeAt`), not composed with its matrix.
    var buffer: [quads.max_quads]Renderer2D.Quad = undefined;
    const made = quads.makeQuads(entry.shape.placeAt(.fromMat4(entry.placement)), &buffer);
    for (entry.placed[0..made.len], made) |*placed, quad| placed.* = .fromQuad(quad);
    entry.count = @intCast(made.len);
}

test "a shape is kept as the quads it draws where it is placed, and a move remakes them" {
    var set: ShapeSet = .init(std.testing.allocator);
    defer set.deinit();
    const outlined: Shape = .{ .kind = .{ .rectangle = .{ .size = .{ .x = 2, .y = 1 } } }, .outline = .{ .width = 0.1 } };
    const handle = try set.add(.{ .index = 0, .generation = 0 }, outlined, (math.Transform2D{ .position = .{ .x = 1, .y = 2, .z = 0.5 } }).mat4(), .world);
    try std.testing.expectEqual(@as(u8, 4), set.entries.get(handle).?.count);
    const before = set.entries.get(handle).?.placed[0].data.affine.origin;
    set.setTransform(handle, (math.Transform2D{ .position = .{ .x = 6, .y = 2, .z = 0.5 } }).mat4());
    const after = set.entries.get(handle).?.placed[0].data.affine.origin;
    try std.testing.expectApproxEqAbs(before[0] + 5, after[0], 1e-5);
    try std.testing.expectApproxEqAbs(before[1], after[1], 1e-5);
}

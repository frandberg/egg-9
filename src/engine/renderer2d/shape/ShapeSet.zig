//! Shapes kept and drawn: each a `Shape` at a placement, reached by a handle the app keeps with its
//! entity. `draw` hands every one to a renderer each frame, in the world or on the screen layer; the
//! app moves one with its entity (`setTransform`).

const std = @import("std");
const utils = @import("utils");

const Renderer2D = @import("../Renderer2D.zig");
const WorldTransform = @import("../../entities/entities.zig").WorldTransform;
const screen = @import("../screen/screen.zig");
const Shape = @import("Shape.zig");
const quads = @import("quads.zig");

const ShapeSet = @This();

/// A shape's identity in a `ShapeSet`.
pub const Handle = utils.SlotHandle(.shape);

pub const Entry = struct {
    shape: Shape,
    /// Where it is: the entity's world placement, or its placement in points on the screen layer.
    transform: WorldTransform,
    space: screen.Space = .world,
};

entries: utils.SlotMap(.shape, Entry),

pub fn init(allocator: std.mem.Allocator) ShapeSet {
    return .{ .entries = .init(allocator) };
}

pub fn deinit(self: *ShapeSet) void {
    self.entries.deinit();
}

/// `shape` added at `transform`.
pub fn add(self: *ShapeSet, shape: Shape, transform: WorldTransform, space: screen.Space) !Handle {
    return self.entries.create(.{ .shape = shape, .transform = transform, .space = space });
}

/// A stale handle is logged and ignored: this is a cleanup path.
pub fn remove(self: *ShapeSet, handle: Handle) void {
    self.entries.destroy(handle);
}

/// The shape `handle` names, or `null` once it is removed — to change its colour or size.
pub fn get(self: *const ShapeSet, handle: Handle) ?*Entry {
    return self.entries.get(handle);
}

/// The shape moved, turned or scaled to `transform`. Nothing for a removed one.
pub fn setTransform(self: *ShapeSet, handle: Handle, transform: WorldTransform) void {
    if (self.entries.get(handle)) |entry| entry.transform = transform;
}

/// Every shape handed to `renderer` for its next frame — in the world, or on the screen layer of
/// `view` — in the order they were added.
pub fn draw(self: *const ShapeSet, renderer: *Renderer2D, view: screen.View) !void {
    var it = self.entries.constIterator();
    while (it.next()) |entry| {
        const shape = entry.value;
        var buffer: [quads.max_quads]Renderer2D.Quad = undefined;
        for (quads.makeQuads(shape.shape.placeAt(shape.space.place(shape.transform, view)), &buffer)) |quad| switch (shape.space) {
            .world => try renderer.draw(quad),
            .screen => try renderer.drawScreen(quad),
        };
    }
}

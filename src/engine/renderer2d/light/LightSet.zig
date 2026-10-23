//! Lights kept and drawn: each a `Light` at a placement, reached by a handle the app keeps with its
//! entity. `draw` hands every one to a renderer each frame; the app moves one with its entity
//! (`setTransform`). Lights are the world's: the screen layer is never lit.

const std = @import("std");
const utils = @import("utils");

const Renderer2D = @import("../Renderer2D.zig");
const WorldTransform = @import("../../entities/entities.zig").WorldTransform;
const Light = @import("Light.zig");

const LightSet = @This();

/// A light's identity in a `LightSet`.
pub const Handle = utils.SlotHandle(.light);

pub const Entry = struct {
    light: Light,
    transform: WorldTransform,
};

entries: utils.SlotMap(.light, Entry),

pub fn init(allocator: std.mem.Allocator) LightSet {
    return .{ .entries = .init(allocator) };
}

pub fn deinit(self: *LightSet) void {
    self.entries.deinit();
}

/// `light` added at `transform`.
pub fn add(self: *LightSet, light: Light, transform: WorldTransform) !Handle {
    return self.entries.create(.{ .light = light, .transform = transform });
}

/// A stale handle is logged and ignored: this is a cleanup path.
pub fn remove(self: *LightSet, handle: Handle) void {
    self.entries.destroy(handle);
}

/// The light `handle` names, or `null` once it is removed — to change its colour or intensity.
pub fn get(self: *const LightSet, handle: Handle) ?*Entry {
    return self.entries.get(handle);
}

/// The light moved to `transform`. Nothing for a removed one.
pub fn setTransform(self: *LightSet, handle: Handle, transform: WorldTransform) void {
    if (self.entries.get(handle)) |entry| entry.transform = transform;
}

/// Every light handed to `renderer` for its next frame, placed (`Light.placeAt`).
pub fn draw(self: *const LightSet, renderer: *Renderer2D) !void {
    var it = self.entries.constIterator();
    while (it.next()) |entry| try renderer.drawLight(entry.value.light.placeAt(entry.value.transform));
}

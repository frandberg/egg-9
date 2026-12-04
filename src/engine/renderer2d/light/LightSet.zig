//! The renderer's lights: each a `Light` placed by its entity, in a group, reached by a handle
//! (`Renderer2D.addLight`). Kept as the point light it casts, placed when it moves. Lights are the
//! world's: the screen layer is never lit.

const std = @import("std");
const math = @import("math");
const utils = @import("utils");

const Renderer2D = @import("../Renderer2D.zig");
const LightPass = @import("../LightPass.zig");
const Light = @import("Light.zig");

const LightSet = @This();

/// A light's identity in the renderer.
pub const Handle = utils.SlotHandle(.light_2d);

const Entry = struct {
    group: Renderer2D.Group,
    visible: bool = true,
    light: Light,
    /// Where its entity is, as it was handed over.
    placement: math.Mat4f,
    /// What it casts there (`Light.placeAt`).
    placed: LightPass.PointLight,
};

entries: utils.SlotMap(.light_2d, Entry),

pub fn init(allocator: std.mem.Allocator) LightSet {
    return .{ .entries = .init(allocator) };
}

pub fn deinit(self: *LightSet) void {
    self.entries.deinit();
}

/// `light` added to `group` at `placement`.
pub fn add(self: *LightSet, group: Renderer2D.Group, light: Light, placement: math.Mat4f) std.mem.Allocator.Error!Handle {
    return self.entries.create(.{ .group = group, .light = light, .placement = placement, .placed = light.placeAt(.fromMat4(placement)) });
}

/// A stale handle is logged and ignored: this is a cleanup path.
pub fn remove(self: *LightSet, handle: Handle) void {
    self.entries.destroy(handle);
}

/// Every light of `group` removed.
pub fn removeGroup(self: *LightSet, group: Renderer2D.Group) void {
    var it = self.entries.iterator();
    while (it.next()) |entry| if (entry.value.group.eql(group)) self.entries.destroy(entry.handle);
}

/// Where the light is, as last handed over; `null` once it is removed.
pub fn transform(self: *const LightSet, handle: Handle) ?math.Mat4f {
    return (self.entries.get(handle) orelse return null).placement;
}

/// The light moved to `placement`. Nothing for a removed one.
pub fn setTransform(self: *LightSet, handle: Handle, placement: math.Mat4f) void {
    const entry = self.entries.get(handle) orelse return;
    entry.placement = placement;
    entry.placed = entry.light.placeAt(.fromMat4(placement));
}

/// The light cast or not. Nothing for a removed one.
pub fn setVisible(self: *LightSet, handle: Handle, visible: bool) void {
    (self.entries.get(handle) orelse return).visible = visible;
}

/// `group`'s visible lights handed to `pass` for its next frame.
pub fn draw(self: *const LightSet, group: Renderer2D.Group, pass: *LightPass) std.mem.Allocator.Error!void {
    var it = self.entries.constIterator();
    while (it.next()) |entry| {
        const light = entry.value;
        if (light.visible and light.group.eql(group)) try pass.draw(light.placed);
    }
}

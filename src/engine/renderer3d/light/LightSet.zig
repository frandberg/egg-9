//! The 3D renderer's lights: each a `Light` placed by its entity, in a group, reached by a handle
//! (`Renderer3D.addLight`). One directional light to a group, which `add` keeps to.

const std = @import("std");
const math = @import("math");
const utils = @import("utils");

const Renderer3D = @import("../Renderer3D.zig");
const ForwardPass = @import("../ForwardPass.zig");
const Light = @import("Light.zig");

const LightSet = @This();

/// A light's identity in the renderer.
pub const Handle = utils.SlotHandle(.light_3d);

const Entry = struct {
    group: Renderer3D.Group,
    visible: bool = true,
    light: Light,
    /// Where its entity is, as it was handed over.
    placement: math.Mat4f,
};

entries: utils.SlotMap(.light_3d, Entry),

pub fn init(allocator: std.mem.Allocator) LightSet {
    return .{ .entries = .init(allocator) };
}

pub fn deinit(self: *LightSet) void {
    self.entries.deinit();
}

/// What `add` fails with: out of memory, and a second directional light in a group.
pub const AddError = std.mem.Allocator.Error || error{DirectionalLightRepeated};

/// `light` added to `group` at `placement`. A group has one directional light, its sun:
/// `error.DirectionalLightRepeated` for another while it has one, shown or hidden.
pub fn add(self: *LightSet, group: Renderer3D.Group, light: Light, placement: math.Mat4f) AddError!Handle {
    if (light.kind == .directional) {
        var it = self.entries.constIterator();
        while (it.next()) |entry| if (entry.value.group.eql(group) and entry.value.light.kind == .directional) return error.DirectionalLightRepeated;
    }
    return self.entries.create(.{ .group = group, .light = light, .placement = placement });
}

/// A stale handle is logged and ignored: this is a cleanup path.
pub fn remove(self: *LightSet, handle: Handle) void {
    self.entries.destroy(handle);
}

/// Every light of `group` removed.
pub fn removeGroup(self: *LightSet, group: Renderer3D.Group) void {
    var it = self.entries.iterator();
    while (it.next()) |entry| if (entry.value.group.eql(group)) self.entries.destroy(entry.handle);
}

/// Where the light is, as last handed over; `null` once it is removed.
pub fn transform(self: *const LightSet, handle: Handle) ?math.Mat4f {
    return (self.entries.get(handle) orelse return null).placement;
}

/// The light moved to `placement`. Nothing for a removed one.
pub fn setTransform(self: *LightSet, handle: Handle, placement: math.Mat4f) void {
    (self.entries.get(handle) orelse return).placement = placement;
}

/// The light cast or not. Nothing for a removed one.
pub fn setVisible(self: *LightSet, handle: Handle, visible: bool) void {
    (self.entries.get(handle) orelse return).visible = visible;
}

/// `group`'s visible directional light, if it has one: the way it shines, and its shadow.
pub fn findSun(self: *const LightSet, group: Renderer3D.Group) ?struct { forward: math.Vec3f, shadow: ?Light.Shadow } {
    var it = self.entries.constIterator();
    while (it.next()) |found| {
        const entry = found.value;
        if (!entry.visible or !entry.group.eql(group)) continue;
        switch (entry.light.kind) {
            .directional => |directional| {
                const m = entry.placement;
                const forward = normalize(.{ m[2][0], m[2][1], m[2][2] });
                return .{ .forward = .{ .x = forward[0], .y = forward[1], .z = forward[2] }, .shadow = directional.shadow };
            },
            .point => {},
        }
    }
    return null;
}

/// `group`'s visible lights handed to `pass` for its next frame: its sun, and each point light.
pub fn draw(self: *const LightSet, group: Renderer3D.Group, pass: *ForwardPass) std.mem.Allocator.Error!void {
    var it = self.entries.constIterator();
    while (it.next()) |found| {
        const entry = found.value;
        if (!entry.visible or !entry.group.eql(group)) continue;
        const light = entry.light;
        const radiance = [3]f32{ light.color.r * light.intensity, light.color.g * light.intensity, light.color.b * light.intensity };
        const m = entry.placement;
        switch (light.kind) {
            .directional => {
                // It shines along its entity's +z; the shader wants the way back toward it.
                const forward = normalize(.{ m[2][0], m[2][1], m[2][2] });
                pass.sun = .{ .toward = .{ -forward[0], -forward[1], -forward[2] }, .radiance = radiance };
            },
            .point => |point| {
                var scale: f32 = 0;
                inline for (0..3) |axis| scale = @max(scale, @sqrt(m[axis][0] * m[axis][0] + m[axis][1] * m[axis][1] + m[axis][2] * m[axis][2]));
                try pass.addLight(.{ .position_range = .{ m[3][0], m[3][1], m[3][2], point.range * scale }, .radiance = radiance ++ [_]f32{0} });
            },
        }
    }
}

fn normalize(v: [3]f32) [3]f32 {
    const length = @sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]);
    if (!(length > 0)) return .{ 0, 0, 1 };
    return .{ v[0] / length, v[1] / length, v[2] / length };
}

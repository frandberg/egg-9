//! The engine's text component: what an authored entity writes, in which font, how large. Where it is
//! written, turned and scaled comes from the entity's world placement (`scene.Hierarchy.world`),
//! whose position is the first line's baseline at the alignment's anchor.

const std = @import("std");
const math = @import("math");
const asset = @import("asset");
const utils = @import("utils");
const layout = @import("layout.zig");
const Placement = @import("quads.zig").Placement;

font: asset.FontHandle,
/// Inline, as every authored string is, so the component stays a plain value; `\n` breaks a line.
/// Longer than 128 bytes is `error.CapacityExceeded` on load.
string: utils.BoundedString(128),
/// The em's height in world units: how large the text is, whatever its font was baked at.
size: f32 = 1,
/// The text's colour, linear, as every tint is (`math.Color`).
color: math.Color = .white,
alignment: layout.Alignment = .left,
/// Out of the light: written at its own colour in a lit scene (`Renderer2D.Quad.unlit`).
unlit: bool = false,
/// A copy written behind it, offset, in its own colour: what keeps a HUD readable over anything.
shadow: ?Shadow = null,

pub const Shadow = @import("quads.zig").Shadow;

/// What writing this text loads, appended to `handles`: its font (`scene2d.findAssets`).
pub fn listAssets(self: @This(), allocator: std.mem.Allocator, handles: *std.ArrayList(asset.Handle)) std.mem.Allocator.Error!void {
    try handles.append(allocator, .{ .font = self.font });
}

/// Where `text.draw` and `text.buildQuads` should write this text for an entity placed at `world`.
pub fn placeAt(self: @This(), world: math.Transform2D) Placement {
    return .{
        .transform = world,
        .size = self.size,
        .color = self.color,
        .alignment = self.alignment,
        .unlit = self.unlit,
        .shadow = self.shadow,
    };
}

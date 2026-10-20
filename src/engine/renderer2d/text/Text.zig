//! The engine's text component: what an authored entity writes, in which font, how large. Where it is
//! written, turned and scaled comes from the entity's `entities.Transform`, whose position is the first
//! line's baseline at the alignment's anchor.

const math = @import("math");
const asset = @import("asset");
const utils = @import("utils");
const Transform = @import("../../entities/entities.zig").Transform;
const layout = @import("layout.zig");
const Placement = @import("quads.zig").Placement;

font: asset.FontHandle,
/// Inline, as every authored string is, so the component stays a plain value; `\n` breaks a line.
/// Longer text — dialogue, anything translated — belongs in an asset of its own (`src/engine/CLAUDE.md`).
string: utils.BoundedString(128),
/// The em's height in world units: how large the text is, whatever its font was baked at.
size: f32 = 1,
/// The text's colour; an editor shows a picker for it, because it is a `Color`.
color: math.Color = .white,
alignment: layout.Alignment = .left,
/// Out of the light: written at its own colour in a lit scene (`Renderer2D.Quad.unlit`).
unlit: bool = false,

/// Where `text.draw` and `text.buildQuads` should write this text for an entity at `transform`.
pub fn placement(self: @This(), transform: Transform) Placement {
    return .{
        .transform = .{ .translation = transform.position, .rotation = transform.rotation, .scale = transform.scale },
        .size = self.size,
        .color = self.color,
        .alignment = self.alignment,
        .unlit = self.unlit,
    };
}

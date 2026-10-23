//! Text: the component an authored entity writes with (`Text`), laying a string out in a font, and
//! drawing it — each glyph a distance-field quad through the sprite pass, sharp at any size
//! (`Quad.Coverage.distance_field`). Fonts are assets baked at build time (`asset.FontLayout`).
//!
//! `draw` writes a string for one frame; `buildQuads` makes a `Text` component's quads to keep. On
//! the screen layer (`Placement.layer = .screen`) a text is placed in the output's pixels — a HUD.
//! Not supported: wrapping to a width, and shaping past pair kerning (ligatures, right-to-left,
//! combining marks).

// `texts.zig`, not `text.zig`: a case-insensitive disk takes that for `Text.zig`.

/// The standard text component: what an entity writes, in which font, how large.
pub const Text = @import("Text.zig");
/// Texts kept and drawn, each reached by a handle. See `TextSet.zig`.
pub const TextSet = @import("TextSet.zig");

const layout = @import("layout.zig");
pub const Alignment = layout.Alignment;
pub const Glyph = layout.Glyph;
pub const Layout = layout.Layout;

const quads = @import("quads.zig");
pub const Placement = quads.Placement;
pub const makeQuad = quads.makeQuad;
pub const draw = quads.draw;
pub const buildQuads = quads.buildQuads;
pub const measureBounds = quads.measureBounds;

test {
    _ = @import("Text.zig");
    _ = @import("layout.zig");
    _ = @import("quads.zig");
    _ = @import("TextSet.zig");
}

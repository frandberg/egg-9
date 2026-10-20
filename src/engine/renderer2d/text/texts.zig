//! Text: the component an authored entity writes with (`Text`), laying a string out in a font, and
//! drawing it — each glyph a distance-field quad, sharp at any size (`Quad.Coverage.distance_field`).
//!
//! **The renderer's, under it** (root `CLAUDE.md`, Structure), as sprites and tilemaps are. Fonts are
//! assets, baked at build time (`asset.FontLayout`, `src/tools/asset_baker/`).
//!
//! `texts.zig`, not `text.zig`, beside `Text.zig`, because the disk this was written on does not tell
//! the two apart — as `sprite/sprites.zig` beside `Sprite.zig`.

/// The standard text component: what an entity writes, in which font, how large.
pub const Text = @import("Text.zig");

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
}

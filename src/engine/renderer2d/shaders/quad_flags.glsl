// `GpuQuad.texture_and_flags` in `SpritePass.zig`: the texture's index in the device's global table in
// the low 25 bits, the flags above it. The Zig constants of the same names are the other half of this
// agreement, and a test in `SpritePass.zig` reads this file to compare them.
const uint index_mask = 0x01FFFFFFu;
// A rig group's composite (`QuadData.silhouette`): the index is the silhouette color image's, the rank
// image's rides in the record's last word and the window of ranks it keeps in its two before.
const uint silhouette_bit = 0x02000000u;
// Cut to the ellipse inscribed in the quad (`Quad.coverage`).
const uint ellipse_bit = 0x04000000u;
// The light does not reach it (`Quad.unlit`).
const uint unlit_bit = 0x08000000u;
// The texel is a distance — a font's glyph (`Quad.coverage`).
const uint distance_bit = 0x10000000u;
// Sampled nearest rather than linear (`Quad.filter`).
const uint nearest_bit = 0x20000000u;
// No texture: the quad is its tint, and the index is 0 and unread.
const uint solid_bit = 0x40000000u;
// The source rect holds the sprite turned 90° clockwise.
const uint rotated_bit = 0x80000000u;
// `GpuQuad.normal_index` for a quad with no normal map, lit flat.
const uint no_normal_map = 0xFFFFFFFFu;

// A sprite quad's colour: what both of the sprite pass's fragment shaders compute, one onto a single
// colour attachment (`batch.frag`), one onto the scene's colour and its unlit mask (`batch_lit.frag`).

layout(location = 0) in vec2 v_tex_coords;
layout(location = 1) in flat uint v_tex_index;
layout(location = 2) in vec4 v_color;
// `GpuQuad`'s flag bits, as `batch.vert` passes them (`quad_flags.glsl`).
layout(location = 3) in flat uint v_flags;
layout(location = 4) in flat uint v_normal_index;
layout(location = 5) in flat vec4 v_axes;

#include "quad_flags.glsl"

// The fragment stage's view of `PushConstants` in `SpritePass.zig`: only the samplers and the encode,
// at the offsets comptime asserts there pin.
layout(push_constant) uniform PushConstants {
  layout(offset = 72) uint linear_sampler;
  uint nearest_sampler;
  // Non-zero when drawing onto a display-referred output whose format is not sRGB, which therefore
  // does not encode on write: the colour is encoded here instead. Zero for the linear scene.
  uint encode_srgb;
} push_constants;

vec4 encoded(vec4 color) {
  if (push_constants.encode_srgb != 0u) color.rgb = linearToSrgb(color.rgb);
  return color;
}

uint findSamplerIndex() {
  return (v_flags & nearest_bit) != 0u ? push_constants.nearest_sampler : push_constants.linear_sampler;
}

// What the normal buffer is written: the surface's normal in the world, x and y as 0..1 for -1..1, and
// a weight of 1 — or, for a quad with no normal map, a solid quad or a glyph, a weight of 0, lit flat.
// The alpha is the colour's coverage, so the normal blends as the colour does.
vec4 shadeNormal(float coverage) {
  if (v_normal_index == no_normal_map || (v_flags & (solid_bit | distance_bit)) != 0u) return vec4(0.5, 0.5, 0.0, coverage);
  vec4 texel = texture(sampler2D(u_textures[nonuniformEXT(v_normal_index)], u_samplers[nonuniformEXT(findSamplerIndex())]), v_tex_coords);
  vec2 local = texel.xy * 2.0 - 1.0;
  // A sprite stored turned 90° clockwise has its normals turned with it: turn them back, anticlockwise.
  if ((v_flags & rotated_bit) != 0u) local = vec2(-local.y, local.x);
  vec2 world = v_axes.xy * local.x + v_axes.zw * local.y;
  return vec4(world * 0.5 + 0.5, 1.0, coverage);
}

vec4 shadeSprite() {
  // A solid quad is its tint. Per primitive, so a 2x2 shading quad never mixes the two branches and
  // the sample below keeps its derivatives.
  if ((v_flags & solid_bit) != 0u) return v_color;
  // Multiplicative tint: white leaves the texture untouched, and alpha scales the whole sprite's
  // opacity, which is what a fade wants.
  // `nonuniformEXT` because v_tex_index is a per-primitive value, so neighbouring fragments in one
  // draw can index different textures. Without it the index is assumed uniform across the
  // invocation group and the wrong texture is sampled for some of them.
  // Which sampler is per quad too, so neighbouring fragments can pick different ones: non-uniform as
  // well.
  uint sampler_index = findSamplerIndex();
  vec4 texel = texture(sampler2D(u_textures[nonuniformEXT(v_tex_index)], u_samplers[nonuniformEXT(sampler_index)]), v_tex_coords);
  if ((v_flags & distance_bit) != 0u) {
    // A distance field (a font's glyph): red is the distance, 0.5 on the edge and more inside. The
    // edge is spread over one screen pixel — `width` is half of how far the distance moves across a
    // pixel, from its screen-space gradient — so it is equally sharp at any size the quad is drawn.
    // Where the field is flat (far inside or out) the gradient is zero, and a floor keeps
    // `smoothstep`'s edges apart, which it needs to be defined.
    float distance = texel.r;
    float width = max(0.5 * length(vec2(dFdx(distance), dFdy(distance))), 1e-4);
    float coverage = smoothstep(0.5 - width, 0.5 + width, distance);
    return vec4(v_color.rgb, v_color.a * coverage);
  }
  return texel * v_color;
}

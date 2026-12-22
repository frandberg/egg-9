// A sprite quad's color: what the sprite pass's fragment shaders compute, onto a single color attachment
// (`batch.frag`), onto the scene's color, its unlit mask and its normal buffer (`batch_lit.frag`), or
// onto the silhouette images' color and slot ranks (`batch_ranked.frag`).

layout(location = 0) in vec2 v_tex_coords;
layout(location = 1) in flat uint v_tex_index;
layout(location = 2) in vec4 v_color;
// `GpuQuad`'s flag bits, as `batch.vert` passes them (`quad_flags.glsl`).
layout(location = 3) in flat uint v_flags;
layout(location = 4) in flat uint v_normal_index;
layout(location = 5) in flat vec4 v_axes;
// A distance field's range in texels (`batch.vert`).
layout(location = 6) in flat float v_field_range;
// Where the fragment is in the quad's own square, and an ellipse's hole (`batch.vert`).
layout(location = 7) in vec2 v_local;
layout(location = 8) in flat float v_ellipse_hole;
// A draw into the silhouette images, its slot's rank; a group's composite, its rank image's index.
layout(location = 9) in flat uint v_extra;
// A rounded quad's box (`batch.vert`); its right radius is `v_field_range`.
layout(location = 10) in flat vec4 v_box;

#include "quad_flags.glsl"

// The fragment stage's view of `PushConstants` in `SpritePass.zig`: only the samplers and the encode,
// at the offsets comptime asserts there pin.
layout(push_constant) uniform PushConstants {
  layout(offset = 72) uint linear_sampler;
  uint nearest_sampler;
  // Non-zero when drawing onto a display-referred output whose format is not sRGB, which therefore
  // does not encode on write: the color is encoded here instead. Zero for the linear scene.
  uint encode_srgb;
#ifdef SPRITE_RANKED
  // The silhouette images' slots' records (`silhouette_member.glsl`), which a draw into them names.
  layout(offset = 88) Members members;
#endif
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
// The alpha is the color's coverage, so the normal blends as the color does.
vec4 shadeNormal(float coverage) {
  if (v_normal_index == no_normal_map || (v_flags & (solid_bit | distance_bit)) != 0u) return vec4(0.5, 0.5, 0.0, coverage);
  vec4 texel = texture(sampler2D(u_textures[nonuniformEXT(v_normal_index)], u_samplers[nonuniformEXT(findSamplerIndex())]), v_tex_coords);
  vec2 local = texel.xy * 2.0 - 1.0;
  // A sprite stored turned 90° clockwise has its normals turned with it: turn them back, counterclockwise.
  if ((v_flags & rotated_bit) != 0u) local = vec2(-local.y, local.x);
  vec2 world = v_axes.xy * local.x + v_axes.zw * local.y;
  return vec4(world * 0.5 + 0.5, 1.0, coverage);
}

// Where in a pixel each of a distance field's four samples is taken, in quarters of the pixel along
// its two screen axes: the centers of its four quarters.
const vec2 quarter_centers[4] = vec2[](vec2(-1.0, -1.0), vec2(1.0, -1.0), vec2(-1.0, 1.0), vec2(1.0, 1.0));

// How much of the pixel a distance field (a font's glyph) covers: its red is the distance, 0.5 on the
// edge and more inside.
float coverDistance(uint sampler_index) {
  // How many of the page's texels the pixel spans, from how fast the coordinates move across it.
  // Affine across a quad, so the same in each of a 2x2 shading quad's pixels, and either branch below
  // keeps the derivatives it takes.
  vec2 across_x = dFdx(v_tex_coords);
  vec2 across_y = dFdy(v_tex_coords);
  vec2 size = vec2(textureSize(sampler2D(u_textures[nonuniformEXT(v_tex_index)], u_samplers[nonuniformEXT(sampler_index)]), 0));
  float texels = max(length(across_x * size), length(across_y * size));
  if (texels <= 1.0) {
    // Drawn at its texels' size or larger: the edge spread over one screen pixel — `width` is half of
    // how far the distance moves across a pixel, from its screen-space gradient — so it is equally
    // sharp at any size the quad is drawn at. Where the field is flat (far inside or out) the gradient
    // is zero, and a floor keeps `smoothstep`'s edges apart, which it needs to be defined.
    float distance = texture(sampler2D(u_textures[nonuniformEXT(v_tex_index)], u_samplers[nonuniformEXT(sampler_index)]), v_tex_coords).r;
    float width = max(0.5 * length(vec2(dFdx(distance), dFdy(distance))), 1e-4);
    return smoothstep(0.5 - width, 0.5 + width, distance);
  }
  // Drawn smaller: one sample would skip whatever lies between pixel centers — a stroke thinner than a
  // pixel, gone in one and back in the next as the view moves — and the gradient flattens wherever the
  // field runs out within a pixel, hardening every edge. So four samples, one at each quarter's center,
  // each read at the mip level made for a quarter's size, and each the share of its quarter inside the
  // edge: the distance at its center against how far the distance moves across it, from the field's
  // range — a ramp, exact for a straight edge while the field is linear across the quarter, where
  // `smoothstep` would undercount a quarter the edge only clips. The span is held to the field's own,
  // where a level averaged past its range reads near the share of its texels inside already. Their
  // mean is how much of the pixel is inside.
  vec2 quarter_x = 0.5 * across_x;
  vec2 quarter_y = 0.5 * across_y;
  float span = min(0.5 * texels / v_field_range, 1.0);
  float coverage = 0.0;
  for (int i = 0; i < 4; ++i) {
    vec2 at = v_tex_coords + 0.5 * (quarter_centers[i].x * quarter_x + quarter_centers[i].y * quarter_y);
    float distance = textureGrad(sampler2D(u_textures[nonuniformEXT(v_tex_index)], u_samplers[nonuniformEXT(sampler_index)]), at, quarter_x, quarter_y).r;
    coverage += clamp((distance - 0.5) / span + 0.5, 0.0, 1.0);
  }
  return 0.25 * coverage;
}

// How much of the pixel the ellipse inscribed in the quad covers, less its hole: the same ellipse
// shrunk to `v_ellipse_hole` of its size. `d` is 1 on the edge, in the quad's own half-sizes, so the
// ellipse fills the quad whatever its proportions, and the edge is spread over one screen pixel from
// how fast `d` moves across it, as a distance field's is. Where `d` is flat — the center, never an
// edge — a floor keeps `smoothstep`'s edges apart. Tapered (`Quad.Ellipse.taper`, in `v_field_range`),
// its height at each x is the ellipse's share of a straight line's from 1 at the left to the taper at
// the right, the taller end the quad's — an egg; at a taper of 1, the ellipse.
float coverEllipse() {
  // Held above 0 past the quad's narrow end, where a solid ellipse's pixel of padding reaches.
  float height = max(mix(1.0, v_field_range, v_local.x + 0.5) / max(1.0, v_field_range), 1e-4);
  float d = length(2.0 * vec2(v_local.x, v_local.y / height));
  float width = max(0.5 * length(vec2(dFdx(d), dFdy(d))), 1e-4);
  float coverage = 1.0 - smoothstep(1.0 - width, 1.0 + width, d);
  if (v_ellipse_hole > 0.0) coverage *= smoothstep(v_ellipse_hole - width, v_ellipse_hole + width, d);
  return coverage;
}

float measureToSegment(vec2 p, vec2 start, vec2 end) {
  vec2 span = end - start;
  float length_squared = dot(span, span);
  float share = length_squared > 0.0 ? clamp(dot(p - start, span) / length_squared, 0.0, 1.0) : 0.0;
  return length(p - (start + span * share));
}

// How far `p`, in a rounded quad's heights from its center, is from its box's edge: negative inside,
// 0 on it — `Quad.Rounded.measureDistance` in `SpritePass.zig`, which a unit test derives by hand. The
// box runs `box.x` long, half `box.y` high at its left end and `box.z` at its right, its corners
// rounded by `box.w` at the left and `right_radius` at the right. The nearest of the edge's pieces —
// each end's straight, each corner's arc, the side between — on the side of the edge `p` is on.
float measureRounded(vec2 p, vec4 box, float right_radius) {
  p.y = abs(p.y);
  float left = -0.5 * box.x;
  float right = 0.5 * box.x;
  vec2 along = normalize(vec2(box.x, box.z - box.y));
  vec2 inward = vec2(along.y, -along.x);
  vec2 left_center = vec2(left + box.w, box.y - box.w * (1.0 - along.y) / along.x);
  vec2 right_center = vec2(right - right_radius, box.z - right_radius * (1.0 + along.y) / along.x);
  float nearest = min(measureToSegment(p, vec2(left, 0.0), vec2(left, left_center.y)),
                      measureToSegment(p, vec2(right, 0.0), vec2(right, right_center.y)));
  nearest = min(nearest, measureToSegment(p, left_center - inward * box.w, right_center - inward * right_radius));
  vec2 from_left = p - left_center;
  bool in_left_cone = from_left.y >= 0.0 && dot(from_left, along) <= 0.0;
  vec2 from_right = p - right_center;
  bool in_right_cone = from_right.y >= 0.0 && dot(from_right, along) >= 0.0;
  if (in_left_cone) nearest = min(nearest, abs(length(from_left) - box.w));
  if (in_right_cone) nearest = min(nearest, abs(length(from_right) - right_radius));
  bool in_box = p.x >= left && p.x <= right && dot(p - vec2(left, box.y), inward) >= 0.0;
  bool in_pocket = (in_left_cone && length(from_left) > box.w) || (in_right_cone && length(from_right) > right_radius);
  return in_box && !in_pocket ? -nearest : nearest;
}

// How much of the pixel a rounded quad's box covers: its distance spread over one screen pixel from how
// fast it moves across the pixel, as an ellipse's is — so the edge is as sharp at any size, turn or
// stretch.
float coverRounded() {
  float distance = measureRounded(vec2(v_local.x * v_box.x, v_local.y), v_box, v_field_range);
  float width = max(0.5 * length(vec2(dFdx(distance), dFdy(distance))), 1e-4);
  return 1.0 - smoothstep(-width, width, distance);
}

// A rig group's composite: the silhouette color image's pixel under the fragment — its texture
// coordinates are in that image's pixels — where its slot's rank is in the window `v_field_range` to
// `v_ellipse_hole`, and nothing elsewhere. The image holds premultiplied color, which the pass's blend
// takes straight.
vec4 compositeSilhouette() {
  ivec2 texel = ivec2(floor(v_tex_coords));
  float rank = floor(texelFetch(sampler2D(u_textures[nonuniformEXT(v_extra)], u_samplers[push_constants.nearest_sampler]), texel, 0).r * 255.0 + 0.5);
  if (rank < v_field_range || rank > v_ellipse_hole) return vec4(0.0);
  vec4 color = texelFetch(sampler2D(u_textures[nonuniformEXT(v_tex_index)], u_samplers[push_constants.nearest_sampler]), texel, 0);
  return color.a > 0.0 ? vec4(color.rgb / color.a, color.a) : vec4(0.0);
}

// The quad's color before an ellipse cuts it.
vec4 findColor() {
  // Per primitive, as the branches below are.
  if ((v_flags & silhouette_bit) != 0u) return compositeSilhouette();
  // A solid quad is its tint. Per primitive, so a 2x2 shading quad never mixes the two branches and
  // the sample below keeps its derivatives.
  if ((v_flags & solid_bit) != 0u) return v_color;
  // Which sampler is per quad, so neighboring fragments can pick different ones: non-uniform, as the
  // texture index is.
  uint sampler_index = findSamplerIndex();
  // Per primitive too.
  if ((v_flags & distance_bit) != 0u) return vec4(v_color.rgb, v_color.a * coverDistance(sampler_index));
  // Multiplicative tint: white leaves the texture untouched, and alpha scales the whole sprite's
  // opacity, which is what a fade wants.
  // `nonuniformEXT` because v_tex_index is a per-primitive value, so neighboring fragments in one
  // draw can index different textures. Without it the index is assumed uniform across the
  // invocation group and the wrong texture is sampled for some of them.
  vec4 texel = texture(sampler2D(u_textures[nonuniformEXT(v_tex_index)], u_samplers[nonuniformEXT(sampler_index)]), v_tex_coords);
  return texel * v_color;
}

vec4 shadeSprite() {
  vec4 color = findColor();
  // Per primitive, as `findColor`'s branches are, so the derivatives `coverEllipse` takes are its own.
  if ((v_flags & ellipse_bit) != 0u) color.a *= coverEllipse();
  if ((v_flags & rounded_bit) != 0u) color.a *= coverRounded();
  return color;
}

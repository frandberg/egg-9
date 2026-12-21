#version 450
#extension GL_ARB_shading_language_include : require
#include "bindless.glsl"
#include "color.glsl"
#include "silhouette_member.glsl"
#define SPRITE_RANKED
#include "sprite.glsl"

// The silhouette images' color, flat — unlit, its texels times its tint, times its slot's tone, so a
// slot's soft edge over an earlier one mixes the two as they would be drawn toned, each by itself — and
// which slot of its group covers the pixel, its rank over 255, twice: wherever it covers any of the
// pixel, and where it covers at least half of it — what the pixel shows of it, so a faint fringe leaves
// the slot under it showing. A pixel's shown slot is always one covering it at all: a slot faded past
// any covering shows nowhere, however whole its shape. Each written whole or not at all (alpha 1 or 0 under the pass's blend), so
// the topmost slot's rank is exact. How much it covers is its own shape's — its texels' alpha, an
// ellipse's cut — not its tint's, which fades the whole slot and moves no edge. The draw's word holds the
// rank in its low byte and its slot's record above it.
layout(location = 0) out vec4 frag_color;
layout(location = 1) out vec4 frag_rank;
layout(location = 2) out vec4 frag_shown;

void main() {
  vec4 color = shadeSprite();
  color.rgb *= findTone(push_constants.members.members[v_extra >> 8], gl_FragCoord.xy);
  frag_color = color;
  float rank = float(v_extra & 0xFFu) / 255.0;
  float coverage = v_color.a > 0.0 ? color.a / v_color.a : 0.0;
  bool covers = color.a >= 1.0 / 255.0;
  frag_rank = vec4(rank, 0.0, 0.0, covers ? 1.0 : 0.0);
  frag_shown = vec4(rank, 0.0, 0.0, covers && coverage >= 0.5 ? 1.0 : 0.0);
}

#version 450
#extension GL_ARB_shading_language_include : require
#include "bindless.glsl"
#include "color.glsl"
#include "silhouette_member.glsl"
#define SPRITE_RANKED
#include "sprite.glsl"

// The silhouette images' color, flat — unlit, its texels times its tint, times its slot's tone, so a
// slot's soft edge over an earlier one mixes the two as they would be drawn toned, each by itself — and
// which slot of its group covers the pixel: its rank over 255 wherever it covers any of it, written
// whole or not at all (alpha 1 or 0 under the pass's blend), so the topmost slot's rank is exact. The
// draw's word holds the rank in its low byte and its slot's record above it.
layout(location = 0) out vec4 frag_color;
layout(location = 1) out vec4 frag_rank;

void main() {
  vec4 color = shadeSprite();
  color.rgb *= findTone(push_constants.members.members[v_extra >> 8], gl_FragCoord.xy);
  frag_color = color;
  frag_rank = vec4(float(v_extra & 0xFFu) / 255.0, 0.0, 0.0, color.a >= 1.0 / 255.0 ? 1.0 : 0.0);
}

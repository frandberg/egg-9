#version 450
#extension GL_ARB_shading_language_include : require
#include "bindless.glsl"
#include "color.glsl"
#include "sprite.glsl"

// The silhouette images' color, flat — unlit, its texels times its tint — and which slot of its group
// covers the pixel: its rank over 255 wherever it covers any of it, written whole or not at all (alpha
// 1 or 0 under the pass's blend), so the topmost slot's rank is exact.
layout(location = 0) out vec4 frag_color;
layout(location = 1) out vec4 frag_rank;

void main() {
  vec4 color = shadeSprite();
  frag_color = color;
  frag_rank = vec4(float(v_extra) / 255.0, 0.0, 0.0, color.a >= 1.0 / 255.0 ? 1.0 : 0.0);
}

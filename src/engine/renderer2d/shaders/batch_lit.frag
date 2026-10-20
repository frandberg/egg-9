#version 450
#extension GL_ARB_shading_language_include : require
#include "bindless.glsl"
#include "color.glsl"
#include "sprite.glsl"

// The scene's colour; its unlit mask: 1 where an unlit quad is on top, blended by the same coverage
// as the colour, so a lit quad over an unlit one uncovers what it covers and the post pass lights it
// again; and its normal buffer, blended alike, which the light pass shades by.
layout(location = 0) out vec4 frag_color;
layout(location = 1) out vec4 frag_unlit;
layout(location = 2) out vec4 frag_normal;

void main() {
  vec4 color = shadeSprite();
  frag_color = color;
  frag_unlit = vec4((v_flags & unlit_bit) != 0u ? 1.0 : 0.0, 0.0, 0.0, color.a);
  frag_normal = shadeNormal(color.a);
}

#version 450
// Twice the size of what it reads, added to what the level holds: the dual filter's upsample, eight
// taps in a diamond a texel out, the edges weighted half the diagonals.
#extension GL_ARB_shading_language_include : require
#include "bindless.glsl"
#include "bloom.glsl"

layout(location = 0) in vec2 v_texcoord;
layout(location = 0) out vec4 frag_color;

void main() {
  vec2 t = params.texel;
  vec3 sum = sampleSource(v_texcoord + vec2(-t.x * 2.0, 0.0));
  sum += sampleSource(v_texcoord + vec2(-t.x, t.y)) * 2.0;
  sum += sampleSource(v_texcoord + vec2(0.0, t.y * 2.0));
  sum += sampleSource(v_texcoord + vec2(t.x, t.y)) * 2.0;
  sum += sampleSource(v_texcoord + vec2(t.x * 2.0, 0.0));
  sum += sampleSource(v_texcoord + vec2(t.x, -t.y)) * 2.0;
  sum += sampleSource(v_texcoord + vec2(0.0, -t.y * 2.0));
  sum += sampleSource(v_texcoord + vec2(-t.x, -t.y)) * 2.0;
  frag_color = vec4(sum / 12.0, 1.0);
}

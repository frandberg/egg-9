#version 450
// The 2D renderer's first bloom level: the dual filter's downsample (`bloom.glsl`) of its scene as lit —
// times the light image at `extra_index0`, except under the unlit mask at `extra_index1` — keeping only
// what is brighter than the threshold.
#extension GL_ARB_shading_language_include : require
#include "bindless.glsl"
#include "lit.glsl"
#include "bloom.glsl"

layout(location = 0) in vec2 v_texcoord;
layout(location = 0) out vec4 frag_color;

vec3 tap(vec2 uv) {
  vec3 color = sampleLit(sampleSource(uv), uv, params.extra_index0, params.extra_index1, params.sampler_index);
  return max(color - vec3(params.threshold), vec3(0.0));
}

void main() {
  frag_color = vec4(BLOOM_DOWNSAMPLE(tap, v_texcoord), 1.0);
}

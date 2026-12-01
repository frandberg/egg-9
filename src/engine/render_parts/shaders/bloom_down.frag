#version 450
// Half the size of what it reads: the dual filter's downsample (`bloom.glsl`). The first level reads
// the scene and keeps only what is brighter than the threshold.
#extension GL_ARB_shading_language_include : require
#include "bindless.glsl"
#include "bloom.glsl"

layout(location = 0) in vec2 v_texcoord;
layout(location = 0) out vec4 frag_color;

vec3 tap(vec2 uv) {
  vec3 color = sampleSource(uv);
  return params.first != 0u ? max(color - vec3(params.threshold), vec3(0.0)) : color;
}

void main() {
  frag_color = vec4(BLOOM_DOWNSAMPLE(tap, v_texcoord), 1.0);
}

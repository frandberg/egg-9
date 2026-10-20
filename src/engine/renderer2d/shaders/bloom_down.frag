#version 450
// Half the size of what it reads: the dual filter's downsample, a centre and four diagonal taps half a
// texel out, each a bilinear average of four texels. The first level reads the lit scene and keeps
// only what is brighter than the threshold.
#extension GL_ARB_shading_language_include : require
#include "bindless.glsl"
#include "color.glsl"
#include "bloom.glsl"

layout(location = 0) in vec2 v_texcoord;
layout(location = 0) out vec4 frag_color;

vec3 sampleScene(vec2 uv) {
  vec3 color = sampleSource(uv);
  if (params.lit != 0u) {
    vec3 light = texture(sampler2D(u_textures[params.light_index], u_samplers[params.sampler_index]), uv).rgb;
    float unlit = texture(sampler2D(u_textures[params.mask_index], u_samplers[params.sampler_index]), uv).r;
    color = lit(color, light, unlit);
  }
  return max(color - vec3(params.threshold), vec3(0.0));
}

vec3 tap(vec2 uv) {
  return params.first != 0u ? sampleScene(uv) : sampleSource(uv);
}

void main() {
  vec2 half_texel = params.texel * 0.5;
  vec3 sum = tap(v_texcoord) * 4.0;
  sum += tap(v_texcoord + vec2(-half_texel.x, -half_texel.y));
  sum += tap(v_texcoord + vec2(half_texel.x, -half_texel.y));
  sum += tap(v_texcoord + vec2(-half_texel.x, half_texel.y));
  sum += tap(v_texcoord + vec2(half_texel.x, half_texel.y));
  frag_color = vec4(sum / 8.0, 1.0);
}

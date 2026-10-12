#version 450
#extension GL_ARB_shading_language_include : require
#include "bindless.glsl"

layout(location = 0) in vec2 v_texcoord;

layout(location = 0) out vec4 frag_color;

// Non-zero when the output attachment is *not* an sRGB format and this shader therefore has to do
// the encode itself. Against an sRGB attachment the hardware encodes on write and doing it here too
// would apply the curve twice.
layout(push_constant) uniform Params {
  uint encode_srgb;
  // The source's element in the global table for this frame slot. Uniform across the draw, so it is
  // indexed without `nonuniformEXT`.
  uint source_index;
  uint sampler_index;
} params;

// The exact sRGB transfer function, not a 2.2 gamma approximation: the linear toe below 0.0031308 is
// what keeps darks from crushing, and it is what the hardware path does, so the two agree.
vec3 linearToSrgb(vec3 linear) {
  vec3 cutoff = step(vec3(0.0031308), linear);
  vec3 low = linear * 12.92;
  vec3 high = 1.055 * pow(max(linear, vec3(0.0)), vec3(1.0 / 2.4)) - 0.055;
  return mix(low, high, cutoff);
}

// The scene target is linear 16-bit float, so this is where scene-referred values become
// display-referred. Blending is off on this pipeline, so alpha is written through rather than
// composited. Tonemapping and colour grading belong here too, ahead of the encode.
void main() {
  vec4 color = texture(sampler2D(u_textures[params.source_index], u_samplers[params.sampler_index]), v_texcoord);
  if (params.encode_srgb != 0u) {
    color.rgb = linearToSrgb(color.rgb);
  }
  frag_color = color;
}

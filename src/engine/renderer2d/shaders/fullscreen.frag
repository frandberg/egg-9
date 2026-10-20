#version 450
#extension GL_ARB_shading_language_include : require
#include "bindless.glsl"
#include "color.glsl"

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
  // `Environment.exposure` and `.tonemap`: 1 and none leave the colour exactly as it was.
  float exposure;
  uint tonemap;
  // Non-zero when lit: the scene is multiplied by the light image at `light_index`.
  uint lit;
  uint light_index;
  uint mask_index;
  // Non-zero when bloom is added, before exposure and the tonemap.
  uint bloom;
  uint bloom_index;
  float bloom_intensity;
} params;

// The scene target is linear 16-bit float, so this is where scene-referred values become
// display-referred: exposed, tonemapped, then encoded. Blending is off on this pipeline, so alpha is
// written through rather than composited.
void main() {
  vec4 color = texture(sampler2D(u_textures[params.source_index], u_samplers[params.sampler_index]), v_texcoord);
  if (params.lit != 0u) {
    // Lit by the light image, except where an unlit quad is on top: there the colour as drawn.
    vec3 light = texture(sampler2D(u_textures[params.light_index], u_samplers[params.sampler_index]), v_texcoord).rgb;
    float unlit = texture(sampler2D(u_textures[params.mask_index], u_samplers[params.sampler_index]), v_texcoord).r;
    color.rgb = lit(color.rgb, light, unlit);
  }
  if (params.bloom != 0u) {
    color.rgb += texture(sampler2D(u_textures[params.bloom_index], u_samplers[params.sampler_index]), v_texcoord).rgb * params.bloom_intensity;
  }
  color.rgb = tonemapped(color.rgb * params.exposure, params.tonemap);
  if (params.encode_srgb != 0u) {
    color.rgb = linearToSrgb(color.rgb);
  }
  frag_color = color;
}

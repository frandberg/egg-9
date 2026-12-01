#version 450
// The 3D scene into the output: exposed, tonemapped, then encoded for the output's format, over the
// whole of it — a full-screen triangle (`fullscreen.vert`).
#extension GL_ARB_shading_language_include : require
#include "bindless.glsl"
#include "color.glsl"

layout(location = 0) in vec2 v_texcoord;

layout(location = 0) out vec4 frag_color;

layout(push_constant) uniform Params {
  // Non-zero when the output is not an sRGB format, so this shader encodes; an sRGB one encodes on
  // write, and encoding here too would apply the curve twice.
  uint encode_srgb;
  uint source_index;
  uint sampler_index;
  float exposure;
  uint tonemap;
} params;

void main() {
  vec4 color = texture(sampler2D(u_textures[params.source_index], u_samplers[params.sampler_index]), v_texcoord);
  color.rgb = tonemapped(color.rgb * params.exposure, params.tonemap);
  if (params.encode_srgb != 0u) color.rgb = linearToSrgb(color.rgb);
  frag_color = vec4(color.rgb, 1.0);
}

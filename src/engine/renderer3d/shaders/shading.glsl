// The 3D forward pass's fragment stage, for `mesh.frag` and `mesh_mask.frag`: a material's texels read
// and lit. Defining ALPHA_MASK first cuts what is below the material's cutoff.
#extension GL_ARB_shading_language_include : require
#include "bindless.glsl"
#include "mesh.glsl"

layout(location = 0) in vec3 in_world;
layout(location = 1) in vec3 in_normal;
layout(location = 2) in vec4 in_tangent;
layout(location = 3) in vec2 in_texcoord;
layout(location = 4) in flat uint in_draw;

layout(location = 0) out vec4 frag_color;

// A texel, or `fallback` for no texture. The index varies by draw, so it is non-uniform.
vec4 sampleOr(uint texture_index, uint sampler_index, vec4 fallback) {
  if (texture_index == no_texture) return fallback;
  return texture(sampler2D(u_textures[nonuniformEXT(texture_index)], u_samplers[nonuniformEXT(sampler_index)]), in_texcoord);
}

void main() {
  Draw draw = push_constants.draws.draws[in_draw];
  FrameData frame = push_constants.frames.frame;
  vec4 base = draw.base_color * sampleOr(draw.textures.x, draw.samplers.x, vec4(1.0));
#ifdef ALPHA_MASK
  if (base.a < draw.emissive_cutoff.w) discard;
#endif
  // Occlusion darkens the ambient alone: it says how much of the sky a point sees.
  float occlusion = 1.0 + draw.factors.w * (sampleOr(draw.textures.w, draw.samplers.w, vec4(1.0)).r - 1.0);
  vec3 emissive = draw.emissive_cutoff.rgb * sampleOr(draw.more_textures.x, draw.more_samplers.x, vec4(1.0)).rgb;
  vec3 color = base.rgb * frame.ambient.rgb * occlusion + emissive;
  frag_color = vec4(color, 1.0);
}

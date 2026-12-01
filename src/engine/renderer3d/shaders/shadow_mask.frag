#version 450
// A masked caster: where its base colour's alpha is below its cutoff it casts nothing.
#extension GL_ARB_shading_language_include : require
#include "bindless.glsl"
#include "mesh.glsl"

layout(location = 0) in vec2 in_texcoord;
layout(location = 1) in flat uint in_draw;

void main() {
  Draw draw = push_constants.draws.draws[in_draw];
  float alpha = draw.base_color.a;
  if (draw.textures.x != no_texture) {
    alpha *= texture(sampler2D(u_textures[nonuniformEXT(draw.textures.x)], u_samplers[nonuniformEXT(draw.samplers.x)]), in_texcoord).a;
  }
  if (alpha < draw.emissive_cutoff.w) discard;
}

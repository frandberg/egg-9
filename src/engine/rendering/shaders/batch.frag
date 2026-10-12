#version 450
#extension GL_ARB_shading_language_include : require
#include "bindless.glsl"

layout(location = 0) out vec4 frag_color;

layout(location = 0) in vec2 v_tex_coords;
layout(location = 1) in flat uint v_tex_index;
layout(location = 2) in vec4 v_color;

// The fragment stage's view of `PushConstants` in `BatchRenderer.zig`: only the sampler, at the offset
// a comptime assert there pins.
layout(push_constant) uniform PushConstants {
  layout(offset = 72) uint sampler_index;
} push_constants;

void main() {
  // Multiplicative tint: white leaves the texture untouched, and alpha scales the whole sprite's
  // opacity, which is what a fade wants.
  // `nonuniformEXT` because v_tex_index is a per-primitive value, so neighbouring fragments in one
  // draw can index different textures. Without it the index is assumed uniform across the
  // invocation group and the wrong texture is sampled for some of them.
  frag_color = texture(sampler2D(u_textures[nonuniformEXT(v_tex_index)], u_samplers[push_constants.sampler_index]), v_tex_coords) * v_color;
}

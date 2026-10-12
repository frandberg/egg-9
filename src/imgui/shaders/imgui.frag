#version 450
#extension GL_ARB_shading_language_include : require
#include "bindless.glsl"

layout(location = 0) in vec2 in_texcoord;
layout(location = 1) in vec4 in_color;
layout(location = 2) in flat uint in_texture_index;

layout(location = 0) out vec4 frag_color;

// The fragment stage's view of `PushConstants` in `Renderer.zig`: only the sampler, at the offset a
// comptime assert there pins.
layout(push_constant) uniform PushConstants {
  layout(offset = 44) uint sampler_index;
} push_constants;

void main() {
  // Uniform within a draw — each ImGui command is its own draw with its own texture — but declared
  // non-uniform anyway, since the index arrives as a varying.
  frag_color = in_color * texture(sampler2D(u_textures[nonuniformEXT(in_texture_index)], u_samplers[push_constants.sampler_index]), in_texcoord);
}

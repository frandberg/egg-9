#version 450
#extension GL_EXT_nonuniform_qualifier : require

layout(location = 0) in vec2 in_texcoord;
layout(location = 1) in vec4 in_color;
layout(location = 2) in flat uint in_texture_index;

layout(location = 0) out vec4 frag_color;

layout(binding = 0) uniform sampler u_sampler;
layout(binding = 1) uniform texture2D u_textures[];

void main() {
  // Uniform within a draw — each ImGui command is its own draw with its own texture — but declared
  // non-uniform anyway, since the index arrives as a varying.
  frag_color = in_color * texture(sampler2D(u_textures[nonuniformEXT(in_texture_index)], u_sampler), in_texcoord);
}

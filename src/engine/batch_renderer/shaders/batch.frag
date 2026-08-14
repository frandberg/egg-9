#version 450

layout(location = 0) out vec4 frag_color;

layout(location = 0) in vec2 v_tex_coords;
layout(location = 1) in flat uint v_tex_index;

layout(binding = 0) uniform sampler u_sampler;
layout(binding = 1) uniform texture2D u_textures[16];

void main() {
  frag_color = texture(sampler2D(u_textures[v_tex_index], u_sampler), v_tex_coords);
}

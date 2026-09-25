
#version 450

layout(location = 0) in vec3 in_position;
layout(location = 1) in vec2 in_texcoord;
layout(location = 2) in uint in_texture_index;
layout(location = 3) in vec4 in_color;

layout(location = 0) out vec2 out_texcoord;
layout(location = 1) out flat uint out_texture_index;
layout(location = 2) out vec4 out_color;

layout(push_constant) uniform PushConstants {
  mat4 u_projection;
} push_constants;

void main() {
  out_texcoord = in_texcoord;
  out_texture_index = in_texture_index;
  out_color = in_color;
  gl_Position = push_constants.u_projection * vec4(in_position, 1.0);
}

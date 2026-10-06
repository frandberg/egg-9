#version 450

layout(set = 0, binding = 0) uniform sampler2D white_texture;
layout(set = 0, binding = 1) uniform Uniforms {
  vec4 tint;
  float intensity;
} uniforms;

layout(std430, set = 0, binding = 2) readonly buffer Palette {
  vec4 colors[];
} palette;
layout(push_constant) uniform Constants {
  vec4 multiplier;
} constants;

layout(location = 0) in vec2 in_uv;

layout(location = 0) out vec4 out_color;

void main() {
  out_color = texture(white_texture, in_uv);
}

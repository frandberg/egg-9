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

layout(location = 0) flat in uint in_color_index;

layout(location = 0) out vec4 out_color;

void main() {
    out_color = texture(white_texture, vec2(0.5)) * uniforms.tint * uniforms.intensity * palette.colors[in_color_index] * constants.multiplier;
}

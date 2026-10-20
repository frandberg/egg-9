#version 450
// Each light a quad over its radius, pulled from a storage buffer by its GPU address as the sprite
// pass pulls its quads: no vertex or index buffer.
#extension GL_EXT_buffer_reference : require

// Must match `GpuLight` in `LightPass.zig`, whose comptime asserts pin its std430 layout.
struct Light {
  vec2 center;
  float radius;
  float intensity;
  vec3 color;
  float falloff;
};

layout(buffer_reference, std430, buffer_reference_align = 16) readonly buffer Lights {
  Light lights[];
};

layout(push_constant) uniform PushConstants {
  mat4 view_projection;
  Lights lights;
} push_constants;

// Where the fragment is within the light's radius, -1..1 on each axis.
layout(location = 0) out vec2 out_local;
layout(location = 1) out flat vec3 out_color;
layout(location = 2) out flat float out_falloff;

const vec2 corner_positions[4] = vec2[](vec2(-1, -1), vec2(1, -1), vec2(1, 1), vec2(-1, 1));
const uint corner_of_vertex[6] = uint[](0, 1, 2, 2, 3, 0);

void main() {
  Light light = push_constants.lights.lights[uint(gl_VertexIndex) / 6u];
  vec2 local = corner_positions[corner_of_vertex[uint(gl_VertexIndex) % 6u]];
  out_local = local;
  out_color = light.color * light.intensity;
  out_falloff = light.falloff;
  gl_Position = push_constants.view_projection * vec4(light.center + local * light.radius, 0.0, 1.0);
}

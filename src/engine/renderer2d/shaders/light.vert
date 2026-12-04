#version 450
// Each light a quad over its radius, pulled from a storage buffer by its GPU address as the sprite
// pass pulls its quads: no vertex or index buffer.
#extension GL_EXT_buffer_reference : require
#extension GL_ARB_shading_language_include : require
#include "quad.glsl"

// Must match `GpuLight` in `LightPass.zig`, whose comptime asserts pin its std430 layout.
struct Light {
  vec2 center;
  float radius;
  float intensity;
  vec3 color;
  float falloff;
  float height;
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
// The fragment's offset from the light's center in world units, and the light's height above the
// plane: the direction the light reaches it from.
layout(location = 3) out vec2 out_offset;
layout(location = 4) out flat float out_height;

void main() {
  Light light = push_constants.lights.lights[findQuadOfVertex()];
  // The unit quad doubled: -1..1, the light's radius either side of its center.
  vec2 local = corner_positions[findCornerOfVertex()] * 2.0;
  out_local = local;
  out_color = light.color * light.intensity;
  out_falloff = light.falloff;
  out_offset = local * light.radius;
  out_height = light.height;
  gl_Position = push_constants.view_projection * vec4(light.center + local * light.radius, 0.0, 1.0);
}

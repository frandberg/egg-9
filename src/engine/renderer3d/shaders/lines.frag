#version 450
// A line's colour, linear, encoded for the output's format: drawn after the post pass, so it keeps its
// colour whatever the scene's exposure and tonemap.
#extension GL_EXT_buffer_reference : require
#extension GL_ARB_shading_language_include : require
#include "lines.glsl"
#include "color.glsl"

layout(location = 0) in flat vec4 in_color;

layout(location = 0) out vec4 frag_color;

void main() {
  vec3 color = in_color.rgb;
  if (push_constants.encode_srgb != 0u) color = linearToSrgb(color);
  frag_color = vec4(color, in_color.a);
}

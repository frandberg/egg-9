#version 450
// A line's color, linear, encoded for the output's format: drawn after the post pass, so it keeps its
// color whatever the scene's exposure and tonemap. Its alpha is the share of the pixel the line covers,
// across it and past its ends, so a slanted line's edge is smooth and one on whole pixels exact.
#extension GL_EXT_buffer_reference : require
#extension GL_ARB_shading_language_include : require
#include "lines.glsl"
#include "color.glsl"

layout(location = 0) in flat vec4 in_color;
layout(location = 1) in noperspective vec2 in_position;
layout(location = 2) in flat vec2 in_extent;

layout(location = 0) out vec4 frag_color;

void main() {
  vec3 color = in_color.rgb;
  if (push_constants.encode_srgb != 0u) color = linearToSrgb(color);
  // How far inside the edge the pixel's center is, plus a half: the pixel's share of the line, for an
  // edge square to it.
  float across = in_extent.y - abs(in_position.y) + 0.5;
  float along = in_extent.y - max(-in_position.x, in_position.x - in_extent.x) + 0.5;
  float coverage = clamp(across, 0.0, 1.0) * clamp(along, 0.0, 1.0);
  frag_color = vec4(color, in_color.a * coverage);
}

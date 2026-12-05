#version 450
// Each line a quad of six vertices, pulled from a storage buffer by its GPU address: its two ends
// projected, cut where the line passes the near plane, and widened square to it on the target by a
// constant number of pixels — so a line reads the same however far it is — and half a pixel more, for
// the fragment shader to fade its edges over.
#extension GL_EXT_buffer_reference : require
#extension GL_ARB_shading_language_include : require
#include "lines.glsl"

layout(location = 0) out flat vec4 out_color;
// Where the fragment is, in pixels: along the line from its start, and across it from its middle.
layout(location = 1) out noperspective vec2 out_position;
// The line's length and half its width, in pixels.
layout(location = 2) out flat vec2 out_extent;

// The quad's corners: 0 and 1 the line's start either side, 2 and 3 its end.
const uint corners[6] = uint[6](0u, 1u, 2u, 2u, 1u, 3u);

void main() {
  Line line = push_constants.lines.lines[gl_VertexIndex / 6];
  uint corner = corners[gl_VertexIndex % 6];
  vec4 start = push_constants.view_projection * vec4(line.from_width.xyz, 1.0);
  vec4 end = push_constants.view_projection * vec4(line.to.xyz, 1.0);
  // In front of the near plane is depth 0 and on; a line wholly behind it draws nothing, one half
  // behind is cut where it crosses.
  if (start.z < 0.0 && end.z < 0.0) {
    gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
    out_color = vec4(0.0);
    out_position = vec2(0.0);
    out_extent = vec2(0.0);
    return;
  }
  if (start.z < 0.0) start = mix(start, end, start.z / (start.z - end.z));
  if (end.z < 0.0) end = mix(end, start, end.z / (end.z - start.z));
  vec2 half_size = push_constants.size * 0.5;
  vec2 start_pixels = start.xy / start.w * half_size;
  vec2 end_pixels = end.xy / end.w * half_size;
  vec2 along = end_pixels - start_pixels;
  float length_pixels = length(along);
  along = length_pixels > 1e-6 ? along / length_pixels : vec2(1.0, 0.0);
  vec2 across = vec2(-along.y, along.x);
  float half_width = line.from_width.w * 0.5;
  // Half a pixel past its edge, where coverage reaches nothing.
  float reach = half_width + 0.5;
  bool at_end = corner >= 2u;
  vec4 at = at_end ? end : start;
  // Half the width past each end too, so a box's edges meet square at its corners.
  float side = (corner % 2u == 0u) ? -reach : reach;
  float past = at_end ? reach : -reach;
  vec2 offset = across * side + along * past;
  out_position = vec2((at_end ? length_pixels : 0.0) + past, side);
  out_extent = vec2(length_pixels, half_width);
  // A hair nearer than it is, so a line on a surface — a collider's outline on its mesh — wins the
  // depth test against it.
  gl_Position = vec4(at.xy + offset / half_size * at.w, at.z - 1e-4 * at.w, at.w);
  out_color = line.color;
}

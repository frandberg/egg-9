// What `lines.vert` and `lines.frag` share: a line as `LinesPass.zig`'s `Record` lays it out — its
// comptime asserts pin the std430 layout — and the pass's push constants.

struct Line {
  // Its start, and its width in pixels.
  vec4 from_width;
  vec4 to;
  // Linear, with alpha.
  vec4 color;
};

layout(buffer_reference, std430, buffer_reference_align = 16) readonly buffer Lines {
  Line lines[];
};

layout(push_constant) uniform PushConstants {
  mat4 view_projection;
  Lines lines;
  // The target's size in pixels.
  vec2 size;
  // Non-zero when the output is not an sRGB format, so the fragment shader encodes.
  uint encode_srgb;
} push_constants;

// What the silhouette pass's shaders share: a region and a slot of one, pulled from storage buffers by
// their GPU addresses, and the push constants naming them.
#extension GL_EXT_buffer_reference : require
#include "silhouette_member.glsl"

// Must match `GpuRegion` in `SilhouettePass.zig`, whose comptime asserts pin its std430 layout.
struct Region {
  // Its rectangle in the images' pixels: x, y, width, height.
  ivec4 rect;
  vec4 outline_color;
  vec4 edge_color;
  // Toward the light, unit length, in the images' pixels — y down.
  vec2 toward_light;
  // In the images' pixels; 0 for none.
  float outline_width;
  float edge_width;
  float shade_offset;
  // 0 for none.
  float shade_darkness;
  // Its slots' records, one per rank from 1.
  uint first_member;
  uint member_count;
};

layout(buffer_reference, std430, buffer_reference_align = 16) readonly buffer Regions {
  Region regions[];
};

layout(push_constant) uniform PushConstants {
  // The images' size in pixels.
  vec2 size;
  Regions regions;
  Members members;
  uint flat_index;
  uint ranks_index;
  uint shown_index;
  uint sampler_index;
} push_constants;

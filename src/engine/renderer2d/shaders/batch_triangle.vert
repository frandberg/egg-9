#version 450
// The sprite pass's triangles, pulled as `batch.vert` pulls its quads: no vertex or index buffer is
// bound, each triangle is one `Triangle` record in a storage buffer the pass rewrites every frame,
// reached through its GPU address pushed as a constant. Its outputs are `batch.vert`'s, so the same
// fragment shaders (`sprite.glsl`) texture, tint, filter and light it.
#extension GL_EXT_buffer_reference : require
#extension GL_ARB_shading_language_include : require
#include "quad_flags.glsl"

// Must match `GpuTriangle` in `SpritePass.zig` byte for byte; a comptime assert there pins its size
// and field offsets to the std430 layout of this struct.
struct Triangle {
  vec2 corners[3];
  // Every corner's z: what the sprite pass sorts by, so the sort and the depth test cannot disagree.
  float depth;
  // The texture's index and the flags above it (`quad_flags.glsl`), one word — a quad's.
  uint texture_and_flags;
  // Each corner's texture coordinates, from the texture's top-left.
  vec2 texcoords[3];
  // The normal map's global index, or `no_normal_map` (`quad_flags.glsl`) for a triangle lit flat.
  uint normal_index;
  // A draw into the silhouette images, its slot's rank in the low byte and its slot's record above it;
  // 0 and unread otherwise (`GpuTriangle.extra`).
  uint extra;
  vec4 tint;
  // Where the image's x and its up lie in the world, unit length: what a normal-mapped texel's normal
  // is turned into the world by, as a quad's axes are. Worked out on the CPU from how the triangle lays
  // its texture coordinates out.
  vec4 axes;
};

layout(buffer_reference, std430, buffer_reference_align = 16) readonly buffer Triangles {
  Triangle triangles[];
};

// `batch.vert`'s block: the address is this frame's triangle buffer.
layout(push_constant) uniform PushConstants {
  mat4 view_projection;
  Triangles triangles;
  uint linear_sampler;
  uint nearest_sampler;
} push_constants;

layout(location = 0) out vec2 out_texcoord;
layout(location = 1) out flat uint out_texture_index;
layout(location = 2) out vec4 out_color;
layout(location = 3) out flat uint out_flags;
layout(location = 4) out flat uint out_normal_index;
layout(location = 5) out flat vec4 out_axes;
// A triangle is never a distance field, an ellipse or a rounded box: these are written and unread.
layout(location = 6) out flat float out_field_range;
layout(location = 7) out vec2 out_local;
layout(location = 8) out flat float out_ellipse_hole;
layout(location = 9) out flat uint out_extra;
layout(location = 10) out flat vec4 out_box;

void main() {
  uint corner = uint(gl_VertexIndex) % 3u;
  Triangle triangle = push_constants.triangles.triangles[uint(gl_VertexIndex) / 3u];

  out_texcoord = triangle.texcoords[corner];
  out_texture_index = triangle.texture_and_flags & index_mask;
  out_flags = triangle.texture_and_flags & ~index_mask;
  out_normal_index = triangle.normal_index;
  out_axes = triangle.axes;
  out_color = triangle.tint;
  out_field_range = 0.0;
  out_local = vec2(0.0);
  out_ellipse_hole = 0.0;
  out_extra = triangle.extra;
  out_box = vec4(0.0);
  gl_Position = push_constants.view_projection * vec4(triangle.corners[corner], triangle.depth, 1.0);
}

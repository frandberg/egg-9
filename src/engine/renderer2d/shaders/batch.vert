#version 450
// Vertex pulling: no vertex or index buffer is bound. Each quad is one `Quad` record in a storage
// buffer that the sprite pass rewrites every frame, reached through its GPU address pushed as a
// constant — so the per-frame-slot buffer needs no descriptor.
#extension GL_EXT_buffer_reference : require
#extension GL_ARB_shading_language_include : require
#include "quad.glsl"
#include "quad_flags.glsl"

// Must match `GpuQuad` in `SpritePass.zig` byte for byte; a comptime assert there pins its size and
// field offsets to the std430 layout of this struct.
struct Quad {
  // The transform's linear part as two columns: (axis_x.xy, axis_y.xy).
  vec4 axes;
  vec3 origin;
  // The texture's index and the flags above it (`quad_flags.glsl`), one word.
  uint texture_and_flags;
  // The source rect in texture space: origin (u, v of its top-left) and size; a rounded quad's box
  // (`GpuQuad.source`).
  vec4 source;
  vec4 tint;
  // The normal map's global index, or `no_normal_map` (`quad_flags.glsl`) for a quad lit flat.
  uint normal_index;
  // A distance field's range in texels (`Quad.DistanceField.range`), an ellipse's taper, a rounded
  // quad's right radius; 0 and unread for any other quad.
  float field_range;
  // An ellipse's hole (`Quad.Ellipse.hole`); 0 and unread for any other quad.
  float ellipse_hole;
  // A draw into the silhouette images, its slot's rank in the low byte and its slot's record above it; a
  // group's composite, its rank image's index (`GpuQuad.extra`).
  uint extra;
};

layout(buffer_reference, std430, buffer_reference_align = 16) readonly buffer Quads {
  Quad quads[];
};

layout(push_constant) uniform PushConstants {
  mat4 view_projection;
  Quads quads;
  // Read by the fragment stage (`sprite.glsl`); declared here too so both stages see one block, up to
  // what the vertex stage needs.
  uint linear_sampler;
  uint nearest_sampler;
  // The target's size in pixels: what a solid quad cut to a shape is padded by a pixel of.
  layout(offset = 96) vec2 target_size;
} push_constants;

layout(location = 0) out vec2 out_texcoord;
layout(location = 1) out flat uint out_texture_index;
layout(location = 2) out vec4 out_color;
// The flag bits above the index, for the fragment stage (`sprite.glsl`) to read.
layout(location = 3) out flat uint out_flags;
layout(location = 4) out flat uint out_normal_index;
// The quad's own x and y in the world, unit length — what a normal-mapped texel's normal is turned
// into the world by, with the quad's turn and any flip in their signs.
layout(location = 5) out flat vec4 out_axes;
// How many texels a distance field takes to run from 0 to 1, for the fragment stage.
layout(location = 6) out flat float out_field_range;
// Where the fragment is in the quad's own square, -0.5..0.5 on each axis, whatever its source rect:
// what an ellipse is cut by.
layout(location = 7) out vec2 out_local;
layout(location = 8) out flat float out_ellipse_hole;
layout(location = 9) out flat uint out_extra;
// A rounded quad's box: its length in heights, its half heights at its left and right, its left radius.
layout(location = 10) out flat vec4 out_box;

// Where each corner samples within the source rect, as fractions of its size from its top-left. V runs
// opposite to Y: texel (0,0) is the image's top-left, and with +y up the quad's *top* corners (2, 3)
// are the ones at +0.5, so they take the rect's top edge. Swap these and every sprite renders
// vertically mirrored — which a symmetric texture would hide.
const vec2 corner_texcoords[4] = vec2[](vec2(0, 1), vec2(1, 1), vec2(1, 0), vec2(0, 0));

vec2 normalizeOrZero(vec2 v) {
  float length_squared = dot(v, v);
  return length_squared > 0.0 ? v * inversesqrt(length_squared) : vec2(0.0);
}

void main() {
  uint quad_index = findQuadOfVertex();
  uint corner = findCornerOfVertex();
  Quad quad = push_constants.quads.quads[quad_index];

  vec2 local = corner_positions[corner];
  // A solid quad cut to its rounded box or its ellipse is drawn a pixel larger along each of its axes,
  // its place in its own square carried on past ±0.5, so where the shape touches the quad's edge the
  // outer half of its edge's spread is drawn too. A textured one is not: past its source rect it would
  // sample its neighbors in the page.
  uint flags = quad.texture_and_flags & ~index_mask;
  if ((flags & solid_bit) != 0u && (flags & (rounded_bit | ellipse_bit)) != 0u) {
    vec4 center = push_constants.view_projection * vec4(quad.origin, 1.0);
    vec2 to_pixels = 0.5 * push_constants.target_size / max(abs(center.w), 1e-6);
    vec2 x_pixels = (push_constants.view_projection * vec4(quad.axes.xy, 0.0, 0.0)).xy * to_pixels;
    vec2 y_pixels = (push_constants.view_projection * vec4(quad.axes.zw, 0.0, 0.0)).xy * to_pixels;
    vec2 pixel = 1.0 / max(vec2(length(x_pixels), length(y_pixels)), vec2(1e-6));
    local *= 1.0 + 2.0 * min(pixel, vec2(1e6));
  }
  // Every vertex of a quad lands on exactly `origin.z`, which is what the sprite pass sorts by — the
  // sort and the depth test cannot disagree.
  vec3 world = vec3(quad.axes.xy * local.x + quad.axes.zw * local.y, 0.0) + quad.origin;

  // Undoing a clockwise rotation is a shift of which corner samples where, not a change to the rect:
  // each sprite corner landed one position clockwise in the page, so each reads the corner one
  // position counterclockwise. The direction is a convention this engine picks — see
  // `asset.AtlasLayout.Frame.rotated`.
  bool rotated = (quad.texture_and_flags & rotated_bit) != 0u;
  uint sample_corner = rotated ? (corner + 3u) % 4u : corner;

  out_texcoord = quad.source.xy + quad.source.zw * corner_texcoords[sample_corner];
  out_texture_index = quad.texture_and_flags & index_mask;
  out_flags = quad.texture_and_flags & ~index_mask;
  out_normal_index = quad.normal_index;
  out_axes = vec4(normalizeOrZero(quad.axes.xy), normalizeOrZero(quad.axes.zw));
  out_color = quad.tint;
  out_field_range = quad.field_range;
  out_local = local;
  out_ellipse_hole = quad.ellipse_hole;
  out_extra = quad.extra;
  out_box = quad.source;
  gl_Position = push_constants.view_projection * vec4(world, 1.0);
}

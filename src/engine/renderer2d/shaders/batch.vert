#version 450
// Vertex pulling: no vertex or index buffer is bound. Each quad is one `Quad` record in a storage
// buffer that the sprite pass rewrites every frame, reached through its GPU address pushed as a
// constant — so the per-frame-slot buffer needs no descriptor, which would have to be rewritten per
// frame. `Features.buffer_device_address` in `vulkan/core.zig` is what guarantees the device honours
// this.
#extension GL_EXT_buffer_reference : require

// Must match `GpuQuad` in `SpritePass.zig` byte for byte; a comptime assert there pins its size and
// field offsets to the std430 layout of this struct.
struct Quad {
  // The transform's linear part as two columns: (axis_x.xy, axis_y.xy).
  vec4 axes;
  vec3 origin;
  // Bits 0-26: the texture's index in the device's global table. Bit 27: unlit — the light does not
  // reach it. Bit 28: the texel is a distance (a font's glyph). Bit 29: sample nearest. Bit 30: solid, no texture — the index is 0 and unread.
  // Bit 31: the source rect holds the sprite turned 90° clockwise. One word rather than four keeps the
  // record at 64 bytes.
  uint texture_and_flags;
  // The source rect in texture space: origin (u, v of its top-left) and size.
  vec4 source;
  vec4 tint;
};

layout(buffer_reference, std430, buffer_reference_align = 16) readonly buffer Quads {
  Quad quads[];
};

layout(push_constant) uniform PushConstants {
  mat4 view_projection;
  Quads quads;
  // Read by `batch.frag`; declared here too so both stages see one block.
  uint linear_sampler;
  uint nearest_sampler;
} push_constants;

layout(location = 0) out vec2 out_texcoord;
layout(location = 1) out flat uint out_texture_index;
layout(location = 2) out vec4 out_color;
// The flag bits above the index, for `batch.frag` to read all but `rotated`.
layout(location = 3) out flat uint out_flags;

// The unit quad, anticlockwise from bottom-left, +y up.
const vec2 corner_positions[4] = vec2[](vec2(-0.5, -0.5), vec2(0.5, -0.5), vec2(0.5, 0.5), vec2(-0.5, 0.5));
// Two triangles per quad: 0-1-2 and 2-3-0. This table is what the static index buffer used to hold.
const uint corner_of_vertex[6] = uint[](0, 1, 2, 2, 3, 0);
// Where each corner samples within the source rect, as fractions of its size from its top-left. V runs
// opposite to Y: texel (0,0) is the image's top-left, and with +y up the quad's *top* corners (2, 3)
// are the ones at +0.5, so they take the rect's top edge. Swap these and every sprite renders
// vertically mirrored — which a symmetric texture would hide.
const vec2 corner_texcoords[4] = vec2[](vec2(0, 1), vec2(1, 1), vec2(1, 0), vec2(0, 0));

const uint index_mask = 0x07FFFFFFu;
const uint rotated_bit = 0x80000000u;

void main() {
  uint quad_index = uint(gl_VertexIndex) / 6u;
  uint corner = corner_of_vertex[uint(gl_VertexIndex) % 6u];
  Quad quad = push_constants.quads.quads[quad_index];

  vec2 local = corner_positions[corner];
  // Every vertex of a quad lands on exactly `origin.z`, which is what the sprite pass sorts by — the
  // sort and the depth test cannot disagree.
  vec3 world = vec3(quad.axes.xy * local.x + quad.axes.zw * local.y, 0.0) + quad.origin;

  // Undoing a clockwise rotation is a shift of which corner samples where, not a change to the rect:
  // each sprite corner landed one position clockwise in the page, so each reads the corner one
  // position anticlockwise. The direction is a convention this engine picks — see
  // `asset.atlas.Frame.rotated`.
  bool rotated = (quad.texture_and_flags & rotated_bit) != 0u;
  uint sample_corner = rotated ? (corner + 3u) % 4u : corner;

  out_texcoord = quad.source.xy + quad.source.zw * corner_texcoords[sample_corner];
  out_texture_index = quad.texture_and_flags & index_mask;
  out_flags = quad.texture_and_flags & ~index_mask;
  out_color = quad.tint;
  gl_Position = push_constants.view_projection * vec4(world, 1.0);
}

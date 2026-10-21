#version 450
// ImGui's vertices and indices, pulled through one storage buffer's GPU address rather than bound as
// vertex and index buffers — the same mechanism the 2D renderer's sprite pass uses, for the same reason: the buffer
// is rewritten every frame, one allocation per frame slot, and an address pushed with the draw needs
// no frame-scoped descriptor.
#extension GL_EXT_buffer_reference : require

// Both read as plain 32-bit words. `ImDrawVert` is 20 bytes (vec2 pos, vec2 uv, packed colour), which
// is not an std430 struct stride, and `ImDrawIdx` is 16-bit; unpacking words avoids requiring the
// scalar-block-layout and 16-bit-storage features for what is two shifts and a mask.
layout(buffer_reference, std430, buffer_reference_align = 4) readonly buffer Words {
  uint words[];
};

layout(push_constant) uniform PushConstants {
  // ImGui's display rectangle to NDC: ndc = position * scale + translate.
  vec2 scale;
  vec2 translate;
  Words vertices;
  Words indices;
  // Added to every index: the draw list's first vertex plus the command's `VtxOffset`. The index
  // position comes in as `gl_VertexIndex`, which the draw's `first_vertex` already offsets.
  uint vertex_base;
  uint texture_index;
  // Non-zero when the output is an sRGB format: ImGui's colours are display (sRGB) values, and the
  // hardware will encode on write, so they are decoded to linear first or they come out washed out.
  uint decode_srgb;
  // Read by `imgui.frag`; declared here too so both stages see one block.
  uint sampler_index;
} push_constants;

layout(location = 0) out vec2 out_texcoord;
layout(location = 1) out vec4 out_color;
layout(location = 2) out flat uint out_texture_index;

vec3 srgbToLinear(vec3 c) {
  // The exact transfer function, not a 2.2 gamma: the hardware's encode on write is its inverse, so
  // an opaque colour lands as ImGui gave it.
  return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), greaterThan(c, vec3(0.04045)));
}

void main() {
  uint position = uint(gl_VertexIndex);
  uint index_word = push_constants.indices.words[position >> 1];
  uint index = (index_word >> ((position & 1u) * 16u)) & 0xFFFFu;

  uint base = (push_constants.vertex_base + index) * 5u;
  vec2 pos = vec2(uintBitsToFloat(push_constants.vertices.words[base]), uintBitsToFloat(push_constants.vertices.words[base + 1u]));
  vec2 uv = vec2(uintBitsToFloat(push_constants.vertices.words[base + 2u]), uintBitsToFloat(push_constants.vertices.words[base + 3u]));
  // `ImU32` is ABGR in memory order, i.e. R in the low byte — exactly `unpackUnorm4x8`'s layout.
  vec4 color = unpackUnorm4x8(push_constants.vertices.words[base + 4u]);
  if (push_constants.decode_srgb != 0u) color.rgb = srgbToLinear(color.rgb);

  out_texcoord = uv;
  out_color = color;
  out_texture_index = push_constants.texture_index;
  gl_Position = vec4(pos * push_constants.scale + push_constants.translate, 0.0, 1.0);
}

#version 450
// The table is declared without a size and indexed with a value that varies between primitives, so
// both of these are required rather than optional. `Features.descriptor_indexing` in
// `vulkan/core.zig` is what guarantees the device can honour them.
#extension GL_EXT_nonuniform_qualifier : require

layout(location = 0) out vec4 frag_color;

layout(location = 0) in vec2 v_tex_coords;
layout(location = 1) in flat uint v_tex_index;
layout(location = 2) in vec4 v_color;

layout(binding = 0) uniform sampler u_sampler;
// Runtime-sized: the real length comes from the layout `BatchRenderer` builds, and most of it is
// deliberately unwritten. This used to be [16], which is what forced a batch to close every time a
// seventeenth texture appeared.
layout(binding = 1) uniform texture2D u_textures[];

void main() {
  // Multiplicative tint: white leaves the texture untouched, and alpha scales the whole sprite's
  // opacity, which is what a fade wants.
  // `nonuniformEXT` because v_tex_index is a per-primitive value, so neighbouring fragments in one
  // draw can index different textures. Without it the index is assumed uniform across the
  // invocation group and the wrong texture is sampled for some of them.
  frag_color = texture(sampler2D(u_textures[nonuniformEXT(v_tex_index)], u_sampler), v_tex_coords) * v_color;
}

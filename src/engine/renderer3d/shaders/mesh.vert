#version 450
// A mesh's vertex pulled by its index — `gl_VertexIndex`, from the bound index buffer — and placed by
// its draw's model, which `gl_InstanceIndex` names: the forward pass draws each submesh as one instance
// whose first instance is its draw.
#extension GL_ARB_shading_language_include : require
#include "mesh.glsl"
#include "mesh_vertex.glsl"

void main() {
  uint draw_index = gl_InstanceIndex;
  writeVertex(placeVertex(push_constants.vertices.vertices[gl_VertexIndex], draw_index), draw_index);
  out_part = uvec2(0x80000000u | push_constants.draws.draws[draw_index].more_textures.z, uint(gl_VertexIndex));
}

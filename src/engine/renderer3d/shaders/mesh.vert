#version 450
// A mesh's vertex pulled by its index — `gl_VertexIndex`, from the bound index buffer — and placed by
// its draw's model, which `gl_InstanceIndex` names: the forward pass draws each submesh as one instance
// whose first instance is its draw.
#extension GL_ARB_shading_language_include : require
#include "mesh.glsl"
#include "mesh_vertex.glsl"

void main() {
  placeVertex(push_constants.vertices.vertices[gl_VertexIndex], gl_InstanceIndex);
}

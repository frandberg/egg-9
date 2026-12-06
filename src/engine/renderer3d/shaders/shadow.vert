#version 450
// A caster's vertex placed in the sun's view (`ShadowPass`), pulled and placed as `mesh.vert` does; its
// texture coordinates and draw passed on for a masked material's holes.
#extension GL_ARB_shading_language_include : require
#include "mesh.glsl"
#include "shadow_vertex.glsl"

void main() {
  placeVertex(push_constants.vertices.vertices[gl_VertexIndex], gl_InstanceIndex);
}

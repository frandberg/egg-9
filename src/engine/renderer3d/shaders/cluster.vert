#version 450
// A cluster's corner (`cluster.glsl`) placed by its submesh's draw, as `mesh.vert` places a submesh's.
#extension GL_ARB_shading_language_include : require
#define CLUSTERS
#include "mesh.glsl"
#include "mesh_vertex.glsl"
#include "cluster.glsl"

void main() {
  Vertex vertex;
  uint draw_index;
  if (pullClusterVertex(vertex, draw_index)) {
    placeVertex(vertex, draw_index);
  } else {
    out_draw = draw_index;
    gl_Position = no_corner;
  }
}

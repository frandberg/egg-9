#version 450
// A cluster's corner (`cluster.glsl`) placed in the sun's view, as `shadow.vert` places a caster's.
#extension GL_ARB_shading_language_include : require
#define CLUSTERS
#include "mesh.glsl"
#include "shadow_vertex.glsl"
#include "cluster.glsl"

void main() {
  Vertex vertex;
  uint draw_index;
  uint cluster;
  if (pullClusterVertex(vertex, draw_index, cluster)) {
    placeVertex(vertex, draw_index);
  } else {
    out_draw = draw_index;
    gl_Position = no_corner;
  }
}

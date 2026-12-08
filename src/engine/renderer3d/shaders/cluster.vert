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
  uint cluster;
  if (pullClusterVertex(vertex, draw_index, cluster)) {
    placeVertex(vertex, draw_index);
    // Three corners a triangle, pulled in order: each of its corners names it.
    out_part = uvec2(cluster, uint(gl_VertexIndex) / 3u);
  } else {
    out_draw = draw_index;
    out_part = uvec2(0u);
    gl_Position = no_corner;
  }
}

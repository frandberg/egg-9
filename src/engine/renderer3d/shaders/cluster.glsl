// A cluster's corner pulled: the instance `gl_InstanceIndex` names in its pipeline's visible list — a
// clustered submesh and one of its mesh's clusters — and the corner `gl_VertexIndex` of the cluster's
// triangles. What `cluster.vert` and `cluster_shadow.vert` share. Each address is read through the
// chain from the push constants, never from a copy of a record holding it.

// Whether the corner is one of the cluster's triangles; its vertex, its draw, and the cluster's index in
// its mesh when it is.
bool pullClusterVertex(out Vertex vertex, out uint draw_index, out uint cluster) {
  uvec2 entry = push_constants.visible.entries[gl_InstanceIndex];
  draw_index = push_constants.instances.instances[entry.x].draw;
  cluster = entry.y;
  uint count = push_constants.instances.instances[entry.x].clusters.clusters[entry.y].triangle_count;
  if (uint(gl_VertexIndex) >= count * 3u) return false;
  uint first_triangle = push_constants.instances.instances[entry.x].clusters.clusters[entry.y].first_triangle;
  uint triangle = push_constants.instances.instances[entry.x].triangles.triangles[first_triangle + uint(gl_VertexIndex) / 3u];
  uint corner = (triangle >> (8u * (uint(gl_VertexIndex) % 3u))) & 255u;
  uint first = push_constants.instances.instances[entry.x].clusters.clusters[entry.y].first_index;
  uint index = push_constants.instances.instances[entry.x].indices.indices[first + corner];
  vertex = push_constants.instances.instances[entry.x].vertices.vertices[index];
  return true;
}

// A corner past the cluster's triangles: outside the view, all three at one point, so its triangle
// draws nothing.
const vec4 no_corner = vec4(2.0, 2.0, 2.0, 1.0);

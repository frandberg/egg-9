// The cluster a mesh shader's threadgroup draws: the entry `gl_WorkGroupID.x` names in its pipeline's
// visible list — a clustered submesh and one of its mesh's clusters — its vertices, each once, and its
// triangles over them. What `cluster.mesh` and `cluster_shadow.mesh` share. Each address is read
// through the chain from the push constants, never from a copy of a record holding it.

// The threads of a cluster's threadgroup, which share out its vertices and its triangles.
layout(local_size_x = 32) in;
layout(triangles, max_vertices = 128, max_primitives = 128) out;

// What a threadgroup draws: the instance and the cluster its entry names, the instance's draw, and the
// cluster's counts.
struct ClusterDrawn {
  uint instance;
  uint cluster;
  uint draw;
  uint vertex_count;
  uint triangle_count;
};

ClusterDrawn findClusterDrawn() {
  uvec2 entry = push_constants.visible.entries[gl_WorkGroupID.x];
  ClusterDrawn drawn;
  drawn.instance = entry.x;
  drawn.cluster = entry.y;
  drawn.draw = push_constants.instances.instances[entry.x].draw;
  drawn.vertex_count = push_constants.instances.instances[entry.x].clusters.clusters[entry.y].vertex_count;
  drawn.triangle_count = push_constants.instances.instances[entry.x].clusters.clusters[entry.y].triangle_count;
  return drawn;
}

// The cluster's vertex `at`: the mesh's vertex its run of the indices names there.
Vertex pullClusterVertex(ClusterDrawn drawn, uint at) {
  uint first = push_constants.instances.instances[drawn.instance].clusters.clusters[drawn.cluster].first_index;
  uint index = push_constants.instances.instances[drawn.instance].indices.indices[first + at];
  return push_constants.instances.instances[drawn.instance].vertices.vertices[index];
}

// The cluster's triangle `at`: its three corners, each a place among the cluster's vertices.
uvec3 pullClusterTriangle(ClusterDrawn drawn, uint at) {
  uint first = push_constants.instances.instances[drawn.instance].clusters.clusters[drawn.cluster].first_triangle;
  uint corners = push_constants.instances.instances[drawn.instance].triangles.triangles[first + at];
  return uvec3(corners & 255u, (corners >> 8u) & 255u, (corners >> 16u) & 255u);
}

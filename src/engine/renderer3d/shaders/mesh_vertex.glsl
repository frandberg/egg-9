// A vertex of a submesh placed by its draw: what `mesh.vert` and `cluster.mesh` hand the forward pass's
// fragment stage, once each has pulled its vertex — a vertex shader its one vertex, a mesh shader each
// of a cluster's, with CLUSTERS defined.

// A vertex placed: where it lands, and what the fragment stage reads of it.
struct Placed {
  vec4 position;
  vec3 world;
  vec3 normal;
  vec4 tangent;
  vec2 texcoord;
  // Where it is in the mesh's own space, which a detail map is laid across.
  vec3 local;
};

Placed placeVertex(Vertex vertex, uint draw_index) {
  Draw draw = push_constants.draws.draws[draw_index];
  vec4 world = draw.model * vec4(vertex.position_u.xyz, 1.0);
  mat3 normal_matrix = mat3(draw.normal_matrix[0].xyz, draw.normal_matrix[1].xyz, draw.normal_matrix[2].xyz);
  Placed placed;
  placed.position = push_constants.view_projection * world;
  placed.world = world.xyz;
  placed.normal = normal_matrix * vertex.normal_v.xyz;
  // A tangent lies in the surface, so the model carries it as it carries a position; its side turns
  // with a mirror, which the cofactors' sign says.
  placed.tangent = vec4(mat3(draw.model) * vertex.tangent.xyz, vertex.tangent.w * draw.normal_matrix[0].w);
  placed.texcoord = vec2(vertex.position_u.w, vertex.normal_v.w);
  placed.local = vertex.position_u.xyz;
  return placed;
}

// What the level of detail drew a triangle as, for a debug coloring (`Renderer3D.Coloring`): its part —
// a cluster, or for a submesh drawn by its levels, the level, its top bit set — and the triangle in it —
// its index in a cluster, or the corner it takes its flat values from in a level. A cluster's is the
// triangle's own; a level's a vertex's, the triangle taking its provoking vertex's.
#ifdef CLUSTERS
layout(location = 0) out vec3 out_world[];
layout(location = 1) out vec3 out_normal[];
layout(location = 2) out vec4 out_tangent[];
layout(location = 3) out vec2 out_texcoord[];
layout(location = 4) out flat uint out_draw[];
layout(location = 5) out vec3 out_local[];
layout(location = 6) perprimitiveEXT out flat uvec2 out_part[];

// The vertex `at` of the threadgroup's.
void writeVertex(uint at, Placed placed, uint draw_index) {
  gl_MeshVerticesEXT[at].gl_Position = placed.position;
  out_world[at] = placed.world;
  out_normal[at] = placed.normal;
  out_tangent[at] = placed.tangent;
  out_texcoord[at] = placed.texcoord;
  out_draw[at] = draw_index;
  out_local[at] = placed.local;
}
#else
layout(location = 0) out vec3 out_world;
layout(location = 1) out vec3 out_normal;
layout(location = 2) out vec4 out_tangent;
layout(location = 3) out vec2 out_texcoord;
layout(location = 4) out flat uint out_draw;
layout(location = 5) out vec3 out_local;
layout(location = 6) out flat uvec2 out_part;

void writeVertex(Placed placed, uint draw_index) {
  gl_Position = placed.position;
  out_world = placed.world;
  out_normal = placed.normal;
  out_tangent = placed.tangent;
  out_texcoord = placed.texcoord;
  out_draw = draw_index;
  out_local = placed.local;
}
#endif

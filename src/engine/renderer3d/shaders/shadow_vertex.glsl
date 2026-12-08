// A caster's vertex placed in the sun's view: what `shadow.vert` and `cluster_shadow.mesh` hand a masked
// caster's fragment stage, its texture coordinates and draw for the material's holes — a vertex shader
// its one vertex, a mesh shader each of a cluster's, with CLUSTERS defined.

#ifdef CLUSTERS
layout(location = 0) out vec2 out_texcoord[];
layout(location = 1) out flat uint out_draw[];

// The vertex `at` of the threadgroup's.
void placeVertex(uint at, Vertex vertex, uint draw_index) {
  out_texcoord[at] = vec2(vertex.position_u.w, vertex.normal_v.w);
  out_draw[at] = draw_index;
  gl_MeshVerticesEXT[at].gl_Position = push_constants.view_projection * push_constants.draws.draws[draw_index].model * vec4(vertex.position_u.xyz, 1.0);
}
#else
layout(location = 0) out vec2 out_texcoord;
layout(location = 1) out flat uint out_draw;

void placeVertex(Vertex vertex, uint draw_index) {
  out_texcoord = vec2(vertex.position_u.w, vertex.normal_v.w);
  out_draw = draw_index;
  gl_Position = push_constants.view_projection * push_constants.draws.draws[draw_index].model * vec4(vertex.position_u.xyz, 1.0);
}
#endif

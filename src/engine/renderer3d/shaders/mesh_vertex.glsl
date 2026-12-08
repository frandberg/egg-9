// A vertex of a submesh placed by its draw: what `mesh.vert` and `cluster.vert` hand the forward
// pass's fragment stage, once each has pulled its vertex.

layout(location = 0) out vec3 out_world;
layout(location = 1) out vec3 out_normal;
layout(location = 2) out vec4 out_tangent;
layout(location = 3) out vec2 out_texcoord;
layout(location = 4) out flat uint out_draw;
// Where it is in the mesh's own space, which a detail map is laid across.
layout(location = 5) out vec3 out_local;
// What the level of detail drew its triangle as, for a debug coloring (`Renderer3D.Coloring`): its
// part — a cluster, or for a submesh drawn by its levels, the level, its top bit set — and the triangle
// in it — its index in a cluster, or the corner it takes its flat values from in a level.
layout(location = 6) out flat uvec2 out_part;

void placeVertex(Vertex vertex, uint draw_index) {
  Draw draw = push_constants.draws.draws[draw_index];
  vec4 world = draw.model * vec4(vertex.position_u.xyz, 1.0);
  mat3 normal_matrix = mat3(draw.normal_matrix[0].xyz, draw.normal_matrix[1].xyz, draw.normal_matrix[2].xyz);
  out_world = world.xyz;
  out_normal = normal_matrix * vertex.normal_v.xyz;
  // A tangent lies in the surface, so the model carries it as it carries a position; its side turns
  // with a mirror, which the cofactors' sign says.
  out_tangent = vec4(mat3(draw.model) * vertex.tangent.xyz, vertex.tangent.w * draw.normal_matrix[0].w);
  out_texcoord = vec2(vertex.position_u.w, vertex.normal_v.w);
  out_draw = draw_index;
  out_local = vertex.position_u.xyz;
  out_part = uvec2(0x80000000u | draw.more_textures.z, uint(gl_VertexIndex));
  gl_Position = push_constants.view_projection * world;
}

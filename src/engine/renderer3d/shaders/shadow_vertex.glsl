// A caster's vertex placed in the sun's view: what `shadow.vert` and `cluster_shadow.vert` hand a masked
// caster's fragment stage, its texture coordinates and draw for the material's holes.

layout(location = 0) out vec2 out_texcoord;
layout(location = 1) out flat uint out_draw;

void placeVertex(Vertex vertex, uint draw_index) {
  out_texcoord = vec2(vertex.position_u.w, vertex.normal_v.w);
  out_draw = draw_index;
  gl_Position = push_constants.view_projection * push_constants.draws.draws[draw_index].model * vec4(vertex.position_u.xyz, 1.0);
}

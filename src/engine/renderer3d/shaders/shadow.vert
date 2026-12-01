#version 450
// A caster's vertex placed in the sun's view (`ShadowPass`), pulled and placed as `mesh.vert` does; its
// texture coordinates and draw passed on for a masked material's holes.
#extension GL_ARB_shading_language_include : require
#include "mesh.glsl"

layout(location = 0) out vec2 out_texcoord;
layout(location = 1) out flat uint out_draw;

void main() {
  Draw draw = push_constants.draws.draws[gl_InstanceIndex];
  Vertex vertex = push_constants.vertices.vertices[gl_VertexIndex];
  out_texcoord = vec2(vertex.position_u.w, vertex.normal_v.w);
  out_draw = gl_InstanceIndex;
  gl_Position = push_constants.view_projection * draw.model * vec4(vertex.position_u.xyz, 1.0);
}

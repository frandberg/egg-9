#version 450
// A mesh's vertex pulled by its index — `gl_VertexIndex`, from the bound index buffer — and placed by
// its draw's model, which `gl_InstanceIndex` names: the forward pass draws each submesh as one instance
// whose first instance is its draw.
#extension GL_ARB_shading_language_include : require
#include "mesh.glsl"

layout(location = 0) out vec3 out_world;
layout(location = 1) out vec3 out_normal;
layout(location = 2) out vec4 out_tangent;
layout(location = 3) out vec2 out_texcoord;
layout(location = 4) out flat uint out_draw;

void main() {
  Draw draw = push_constants.draws.draws[gl_InstanceIndex];
  Vertex vertex = push_constants.vertices.vertices[gl_VertexIndex];
  vec4 world = draw.model * vec4(vertex.position_u.xyz, 1.0);
  mat3 normal_matrix = mat3(draw.normal_matrix[0].xyz, draw.normal_matrix[1].xyz, draw.normal_matrix[2].xyz);
  out_world = world.xyz;
  out_normal = normal_matrix * vertex.normal_v.xyz;
  // A tangent lies in the surface, so the model carries it as it carries a position; its side turns
  // with a mirror, which the cofactors' sign says.
  out_tangent = vec4(mat3(draw.model) * vertex.tangent.xyz, vertex.tangent.w * draw.normal_matrix[0].w);
  out_texcoord = vec2(vertex.position_u.w, vertex.normal_v.w);
  out_draw = gl_InstanceIndex;
  gl_Position = push_constants.view_projection * world;
}

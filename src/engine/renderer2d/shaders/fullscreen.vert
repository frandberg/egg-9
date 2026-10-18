#version 450

layout(location = 0) out vec2 out_texcoord;

// A full-screen *triangle*, not a quad: three vertices generated from gl_VertexIndex, so this needs
// no vertex buffer, no index buffer and no vertex input state at all. The triangle is twice the
// size of the screen and gets clipped, which avoids the diagonal seam a two-triangle quad puts
// through the middle of every pixel it shares.
//
//   index 0 -> uv (0,0) -> ndc (-1,-1)   top-left
//   index 1 -> uv (2,0) -> ndc ( 3,-1)   off-screen right
//   index 2 -> uv (0,2) -> ndc (-1, 3)   off-screen below
//
// The orientation is an identity copy without a flip, unlike the quad path in the sprite pass: uv.y=0
// maps to ndc.y=-1, which is the top in Vulkan, and samples texel row 0, which is also the top.
void main() {
  vec2 uv = vec2((gl_VertexIndex << 1) & 2, gl_VertexIndex & 2);
  out_texcoord = uv;
  gl_Position = vec4(uv * 2.0 - 1.0, 0.0, 1.0);
}

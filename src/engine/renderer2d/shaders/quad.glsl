// A quad pulled as six vertices with no vertex or index buffer, as the sprite and light passes draw
// theirs: which quad and which corner a vertex is, and where the corner lies on a unit square.

// The unit quad, anticlockwise from bottom-left, +y up.
const vec2 corner_positions[4] = vec2[](vec2(-0.5, -0.5), vec2(0.5, -0.5), vec2(0.5, 0.5), vec2(-0.5, 0.5));
// Two triangles per quad: 0-1-2 and 2-3-0. This table is what a static index buffer used to hold.
const uint corner_of_vertex[6] = uint[](0, 1, 2, 2, 3, 0);

uint findQuadOfVertex() {
  return uint(gl_VertexIndex) / 6u;
}

uint findCornerOfVertex() {
  return corner_of_vertex[uint(gl_VertexIndex) % 6u];
}

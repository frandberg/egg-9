#version 450
// Each region of the silhouette images a quad over its rectangle, pulled from a storage buffer by its
// GPU address as the sprite pass pulls its quads: no vertex or index buffer.
#extension GL_ARB_shading_language_include : require
#include "quad.glsl"
#include "silhouette.glsl"

layout(location = 0) out flat uint out_region;

void main() {
  uint index = findQuadOfVertex();
  Region region = push_constants.regions.regions[index];
  // The unit quad's corner as a fraction of the rectangle, from its top-left.
  vec2 corner = corner_positions[findCornerOfVertex()] + 0.5;
  vec2 pixel = vec2(region.rect.xy) + corner * vec2(region.rect.zw);
  out_region = index;
  // The images' pixels count down from their top-left, which is clip space's y of -1.
  gl_Position = vec4(pixel / push_constants.size * 2.0 - 1.0, 0.0, 1.0);
}

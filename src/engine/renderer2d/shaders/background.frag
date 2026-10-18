#version 450
#extension GL_ARB_shading_language_include : require
// The indices are push constants, uniform across the draw, so `nonuniformEXT` is not needed.
#include "bindless.glsl"

// From `fullscreen.vert`: 0..1 across the target, top-left origin.
layout(location = 0) in vec2 v_texcoord;

layout(location = 0) out vec4 frag_color;

// One layer. Must match `BackgroundPass.PushConstants` byte for byte; the Zig side asserts the
// offsets.
layout(push_constant) uniform Layer {
  // NDC -> world, as an affine map: world = camera + ndc.x * ndc_x + ndc.y * ndc_y. Carries the
  // camera's zoom, rotation and the projection's Y negation, so nothing here re-derives them.
  vec2 ndc_x;
  vec2 ndc_y;
  vec2 camera;
  vec2 offset;
  vec2 tile_size;
  vec2 parallax;
  vec4 tint;
  uint texture_index;
  // Bit 0: repeat vertically. Without it the layer is one band of tiles, transparent above and below.
  uint flags;
  uint sampler_index;
} layer;

void main() {
  vec2 ndc = v_texcoord * 2.0 - 1.0;
  vec2 world = layer.camera + ndc.x * layer.ndc_x + ndc.y * layer.ndc_y;
  // Parallax 1 leaves the layer fixed in the world; 0 moves it with the camera, fixing it on screen.
  // In between it lags the camera by the remaining fraction.
  vec2 tiles = (world - layer.camera * (1.0 - layer.parallax) - layer.offset) / layer.tile_size;
  // World +y is up and texel row 0 is the top, so V runs against y. Not wrapped here: the sampler
  // repeats, and a continuous coordinate keeps the derivatives smooth across each seam.
  vec2 uv = vec2(tiles.x, 1.0 - tiles.y);
  // Sampled before the band's edge discards anything: the level is chosen from derivatives across a
  // 2x2 quad of pixels, which are undefined once a neighbour has been discarded — at the band's top and
  // bottom edge, where mipmaps would pick a wrong level.
  vec4 texel = texture(sampler2D(u_textures[layer.texture_index], u_samplers[layer.sampler_index]), uv);
  if ((layer.flags & 1u) == 0u && (tiles.y < 0.0 || tiles.y >= 1.0)) {
    discard;
  }
  frag_color = texel * layer.tint;
}

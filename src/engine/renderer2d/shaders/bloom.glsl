// What both bloom shaders read: one push block for the downsample and the upsample.
layout(push_constant) uniform Params {
  // The image sampled, and one of its texels in texture space.
  uint source_index;
  uint sampler_index;
  vec2 texel;
  // The first downsample reads the scene: lit by `light_index` through `mask_index` when `lit`, and
  // only what is brighter than `threshold`.
  uint first;
  uint lit;
  uint light_index;
  uint mask_index;
  float threshold;
} params;

vec3 sampleSource(vec2 uv) {
  return texture(sampler2D(u_textures[params.source_index], u_samplers[params.sampler_index]), uv).rgb;
}

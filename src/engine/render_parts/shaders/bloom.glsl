// What every bloom shader reads (`render_parts/BloomPass.zig`): one push block for the downsamples and
// the upsample.
layout(push_constant) uniform Params {
  // The image sampled, and one of its texels in texture space.
  uint source_index;
  uint sampler_index;
  vec2 texel;
  // The first downsample reads the scene and keeps only what is brighter than `threshold`; a
  // renderer's own first downsample may read two images more beside it.
  uint first;
  uint extra_index0;
  uint extra_index1;
  float threshold;
} params;

vec3 sampleSource(vec2 uv) {
  return texture(sampler2D(u_textures[params.source_index], u_samplers[params.sampler_index]), uv).rgb;
}

// The dual filter's downsample of `tap`: a center and four diagonal taps half a texel out, each a
// bilinear average of four texels.
#define BLOOM_DOWNSAMPLE(tap, uv) \
  (((tap(uv) * 4.0) + tap(uv + vec2(-params.texel.x * 0.5, -params.texel.y * 0.5)) + \
    tap(uv + vec2(params.texel.x * 0.5, -params.texel.y * 0.5)) + \
    tap(uv + vec2(-params.texel.x * 0.5, params.texel.y * 0.5)) + \
    tap(uv + vec2(params.texel.x * 0.5, params.texel.y * 0.5))) / 8.0)

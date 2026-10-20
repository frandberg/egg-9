// The scene lit at a point: its light image and unlit mask sampled there and applied (`lit`, in
// `color.glsl`) — what the post pass shows and what bloom's first level keeps the bright part of.
// Needs `bindless.glsl` and `color.glsl` before it.

vec3 sampleLit(vec3 color, vec2 uv, uint light_index, uint mask_index, uint sampler_index) {
  vec3 light = texture(sampler2D(u_textures[light_index], u_samplers[sampler_index]), uv).rgb;
  float unlit = texture(sampler2D(u_textures[mask_index], u_samplers[sampler_index]), uv).r;
  return lit(color, light, unlit);
}

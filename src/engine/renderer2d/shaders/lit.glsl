// The 2D scene lit at a point: its light image and unlit mask sampled there and applied — what the post
// pass shows and what bloom's first level keeps the bright part of. Needs `bindless.glsl` before it.

// The scene's colour as lit: multiplied by the light image, except where the unlit mask says an unlit
// quad is on top. The one statement of it, for the post pass and bloom alike.
vec3 lit(vec3 color, vec3 light, float unlit) {
  return color * mix(light, vec3(1.0), unlit);
}

vec3 sampleLit(vec3 color, vec2 uv, uint light_index, uint mask_index, uint sampler_index) {
  vec3 light = texture(sampler2D(u_textures[light_index], u_samplers[sampler_index]), uv).rgb;
  float unlit = texture(sampler2D(u_textures[mask_index], u_samplers[sampler_index]), uv).r;
  return lit(color, light, unlit);
}

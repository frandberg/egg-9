#version 450
// A light's contribution, added to the light image: full at its centre, falling to nothing at its
// radius as `(1 - d / radius) ^ falloff` — and, where a normal-mapped quad is on top, shaded by how
// squarely it faces the light (`N·L`, the light `height` above the plane). Where the normal buffer's
// weight is 0 — a quad lit flat, the background — it is the falloff alone, exactly.
#extension GL_ARB_shading_language_include : require
#include "bindless.glsl"

layout(location = 0) in vec2 v_local;
layout(location = 1) in flat vec3 v_color;
layout(location = 2) in flat float v_falloff;
layout(location = 3) in vec2 v_offset;
layout(location = 4) in flat float v_height;

// `PushConstants` in `LightPass.zig`, from the offset its comptime assert pins.
layout(push_constant) uniform PushConstants {
  layout(offset = 72) uint normals_index;
  uint sampler_index;
} push_constants;

layout(location = 0) out vec4 frag_color;

void main() {
  float reach = max(1.0 - length(v_local), 0.0);
  // The normal buffer and the light image are the scene's size, so a pixel here is that pixel there.
  vec4 surface = texelFetch(sampler2D(u_textures[push_constants.normals_index], u_samplers[push_constants.sampler_index]), ivec2(gl_FragCoord.xy), 0);
  float shade = 1.0;
  if (surface.b > 0.0) {
    vec2 xy = surface.rg * 2.0 - 1.0;
    vec3 normal = vec3(xy, sqrt(max(1.0 - dot(xy, xy), 0.0)));
    vec3 toward = normalize(vec3(-v_offset, v_height));
    shade = mix(1.0, max(dot(normal, toward), 0.0), surface.b);
  }
  frag_color = vec4(v_color * pow(reach, v_falloff) * shade, 1.0);
}

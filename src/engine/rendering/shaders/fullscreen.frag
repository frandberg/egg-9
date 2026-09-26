#version 450
// Required to index a runtime-sized descriptor array at all, even though the index below is uniform.
// Note that is the *extension*; the `nonuniformEXT()` qualifier is a separate thing and is not needed
// here — see the table declaration.
#extension GL_EXT_nonuniform_qualifier : require

layout(location = 0) in vec2 v_texcoord;

layout(location = 0) out vec4 frag_color;

layout(binding = 0) uniform sampler u_sampler;
// A bindless table, not a single image: the source is an offscreen target, which is one image per
// frame in flight. All of them live here and `Params.source_index` picks the current one.
//
// Indexed *without* `nonuniformEXT`, unlike `batch.frag`: the index comes from a push constant, so it
// is uniform across the whole draw and the qualifier would only cost performance.
layout(binding = 1) uniform texture2D u_sources[];

// Non-zero when the output attachment is *not* an sRGB format and this shader therefore has to do
// the encode itself. Against an sRGB attachment the hardware encodes on write and doing it here too
// would apply the curve twice.
layout(push_constant) uniform Params {
  uint encode_srgb;
  uint source_index;
} params;

// The exact sRGB transfer function, not a 2.2 gamma approximation: the linear toe below 0.0031308 is
// what keeps darks from crushing, and it is what the hardware path does, so the two agree.
vec3 linearToSrgb(vec3 linear) {
  vec3 cutoff = step(vec3(0.0031308), linear);
  vec3 low = linear * 12.92;
  vec3 high = 1.055 * pow(max(linear, vec3(0.0)), vec3(1.0 / 2.4)) - 0.055;
  return mix(low, high, cutoff);
}

// The scene target is linear 16-bit float, so this is where scene-referred values become
// display-referred. Blending is off on this pipeline, so alpha is written through rather than
// composited. Tonemapping and colour grading belong here too, ahead of the encode.
void main() {
  vec4 color = texture(sampler2D(u_sources[params.source_index], u_sampler), v_texcoord);
  if (params.encode_srgb != 0u) {
    color.rgb = linearToSrgb(color.rgb);
  }
  frag_color = color;
}

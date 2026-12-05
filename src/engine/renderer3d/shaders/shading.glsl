// The 3D forward pass's fragment stage, for `mesh.frag` and `mesh_mask.frag`: a material's texels read
// and lit. Defining ALPHA_MASK first cuts what is below the material's cutoff.
#extension GL_ARB_shading_language_include : require
#include "bindless.glsl"
#include "mesh.glsl"

layout(location = 0) in vec3 in_world;
layout(location = 1) in vec3 in_normal;
layout(location = 2) in vec4 in_tangent;
layout(location = 3) in vec2 in_texcoord;
layout(location = 4) in flat uint in_draw;

layout(location = 0) out vec4 frag_color;

// A texel, or `fallback` for no texture. The index varies by draw, so it is non-uniform.
vec4 sampleOr(uint texture_index, uint sampler_index, vec4 fallback) {
  if (texture_index == no_texture) return fallback;
  return texture(sampler2D(u_textures[nonuniformEXT(texture_index)], u_samplers[nonuniformEXT(sampler_index)]), in_texcoord);
}

const float pi = 3.14159265358979;

// Trowbridge-Reitz (GGX): how much of the surface's microfacets face `n·h`, at roughness² `a`.
float distributeMicrofacets(float n_dot_h, float a) {
  float a2 = a * a;
  float d = n_dot_h * n_dot_h * (a2 - 1.0) + 1.0;
  return a2 / (pi * d * d);
}

// Smith's height-correlated masking and shadowing, folded with the 1 / (4 n·l n·v) of the specular term.
float maskMicrofacets(float n_dot_v, float n_dot_l, float a) {
  float a2 = a * a;
  float from_view = n_dot_l * sqrt(n_dot_v * n_dot_v * (1.0 - a2) + a2);
  float from_light = n_dot_v * sqrt(n_dot_l * n_dot_l * (1.0 - a2) + a2);
  return 0.5 / (from_view + from_light);
}

// Schlick's Fresnel: how much is reflected at `v·h`, from `f0` square on.
vec3 reflectFresnel(float v_dot_h, vec3 f0) {
  return f0 + (1.0 - f0) * pow(1.0 - v_dot_h, 5.0);
}

// What a surface sends toward the viewer from light of `radiance` arriving from `l`: Lambert's diffuse,
// for what is not reflected and not a metal's, beside the microfacet specular.
vec3 shade(vec3 n, vec3 v, vec3 l, vec3 radiance, vec3 base, float metallic, float a) {
  float n_dot_l = dot(n, l);
  if (n_dot_l <= 0.0) return vec3(0.0);
  float n_dot_v = max(dot(n, v), 1e-4);
  vec3 h = normalize(l + v);
  vec3 f0 = mix(vec3(0.04), base, metallic);
  vec3 fresnel = reflectFresnel(max(dot(v, h), 0.0), f0);
  vec3 specular = distributeMicrofacets(max(dot(n, h), 0.0), a) * maskMicrofacets(n_dot_v, n_dot_l, a) * fresnel;
  vec3 diffuse = (1.0 - fresnel) * (1.0 - metallic) * base / pi;
  return (diffuse + specular) * radiance * n_dot_l;
}

// How much of the sun reaches `world`: 1 lit, 0 in shadow, between on a shadow's edge — the shadow map's
// texels around the point compared with its depth in the sun's view, nine of them, each lit or not. The
// point is moved out along its surface's normal by a texel and a half first, so a surface does not
// shadow itself where its depth rounds across a texel. Lit where there is no map, past the shadow
// distance, and outside the map.
float findSunLight(FrameData frame, vec3 world, vec3 normal) {
  if (frame.shadow_map == no_texture) return 1.0;
  if (distance(world, frame.camera_position.xyz) > frame.shadow_distance) return 1.0;
  vec4 clip = frame.shadow_view_projection * vec4(world + normal * (frame.shadow_texel * 1.5), 1.0);
  vec3 ndc = clip.xyz / clip.w;
  // NDC to the map's texture coordinates: the map was drawn through the same view, so -1 is its top row.
  vec2 uv = ndc.xy * 0.5 + 0.5;
  if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0))) || ndc.z > 1.0) return 1.0;
  vec2 texel = 1.0 / vec2(textureSize(sampler2D(u_textures[frame.shadow_map], u_samplers[frame.shadow_sampler]), 0));
  float lit = 0.0;
  for (int y = -1; y <= 1; y++) {
    for (int x = -1; x <= 1; x++) {
      float depth = texture(sampler2D(u_textures[frame.shadow_map], u_samplers[frame.shadow_sampler]), uv + vec2(x, y) * texel).r;
      lit += ndc.z <= depth ? 1.0 : 0.0;
    }
  }
  return lit / 9.0;
}

// The surface's normal: its vertex normal, bent by its normal texture where it has one, turned to face
// the viewer on a double-sided material's back.
vec3 findNormal(Draw draw) {
  vec3 n = normalize(in_normal);
  if (draw.textures.z != no_texture) {
    // Made square to the normal, which interpolation leaves it not quite.
    vec3 t = normalize(in_tangent.xyz - n * dot(n, in_tangent.xyz));
    vec3 b = cross(n, t) * in_tangent.w;
    vec3 texel = sampleOr(draw.textures.z, draw.samplers.z, vec4(0.5, 0.5, 1.0, 1.0)).xyz * 2.0 - 1.0;
    texel.xy *= draw.factors.z;
    n = normalize(t * texel.x + b * texel.y + n * texel.z);
  }
  return gl_FrontFacing ? n : -n;
}

void main() {
  Draw draw = push_constants.draws.draws[in_draw];
  FrameData frame = push_constants.frames.frame;
  vec4 base = draw.base_color * sampleOr(draw.textures.x, draw.samplers.x, vec4(1.0));
  float alpha = 1.0;
#ifdef ALPHA_MASK
  float cutoff = draw.emissive_cutoff.w;
  if (frame.alpha_to_coverage != 0u) {
    // Sharpened to a ramp one pixel wide about the cutoff, which alpha-to-coverage turns into the share
    // of the pixel's samples the surface covers: an edge as smooth as a triangle's.
    alpha = clamp((base.a - cutoff) / max(fwidth(base.a), 1e-4) + 0.5, 0.0, 1.0);
    if (alpha <= 0.0) discard;
  } else if (base.a < cutoff) {
    discard;
  }
#endif
  // Roughness in green, metallic in blue, as glTF packs them.
  vec4 packed = sampleOr(draw.textures.y, draw.samplers.y, vec4(1.0));
  float metallic = clamp(draw.factors.x * packed.b, 0.0, 1.0);
  float roughness = clamp(draw.factors.y * packed.g, 0.045, 1.0);
  float a = roughness * roughness;
  vec3 n = findNormal(draw);
  vec3 v = normalize(frame.camera_position.xyz - in_world);

  // Occlusion darkens the ambient alone: it says how much of the sky a point sees.
  float occlusion = 1.0 + draw.factors.w * (sampleOr(draw.textures.w, draw.samplers.w, vec4(1.0)).r - 1.0);
  vec3 color = base.rgb * frame.ambient.rgb * occlusion;
  if (frame.sun_direction.w != 0.0) {
    vec3 surface = normalize(in_normal) * (gl_FrontFacing ? 1.0 : -1.0);
    float sun = findSunLight(frame, in_world, surface);
    color += shade(n, v, frame.sun_direction.xyz, frame.sun_radiance.rgb * sun, base.rgb, metallic, a);
  }
  // The lights of this fragment's cluster alone: its tile of the target, and its slice of depth.
  uvec2 cell = uvec2(0u);
  if (frame.light_count > 0u) {
    uvec2 tile = min(uvec2(gl_FragCoord.xy / frame.cluster_tile), uvec2(cluster_tiles_x - 1u, cluster_tiles_y - 1u));
    float depth = dot(frame.depth_axis.xyz, in_world) + frame.depth_axis.w;
    float x = frame.cluster_logarithmic != 0u ? log(max(depth, 1e-6)) : depth;
    uint slice = uint(clamp(floor(x * frame.cluster_slice_scale - frame.cluster_slice_bias), 0.0, float(cluster_slices - 1u)));
    // Through the push constants, not the copy above: a buffer address copied out of a buffer within a
    // struct reads nothing on MoltenVK, though the struct's other members arrive.
    cell = push_constants.frames.frame.cluster_cells.cells[(slice * cluster_tiles_y + tile.y) * cluster_tiles_x + tile.x];
  }
  for (uint at = 0u; at < cell.y; at++) {
    uint index = push_constants.frames.frame.cluster_lights.indices[cell.x + at];
    PointLight light = push_constants.frames.frame.lights.lights[index];
    vec3 to_light = light.position_range.xyz - in_world;
    float distance_squared = max(dot(to_light, to_light), 1e-4);
    // The inverse square, windowed to nothing at its range so it ends where its bound says.
    float reach = distance_squared / (light.position_range.w * light.position_range.w);
    float window = clamp(1.0 - reach * reach, 0.0, 1.0);
    vec3 radiance = light.radiance.rgb * (window * window / distance_squared);
    color += shade(n, v, to_light * inversesqrt(distance_squared), radiance, base.rgb, metallic, a);
  }
  color += draw.emissive_cutoff.rgb * sampleOr(draw.more_textures.x, draw.more_samplers.x, vec4(1.0)).rgb;
  frag_color = vec4(color, alpha);
}

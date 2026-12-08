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
layout(location = 5) in vec3 in_local;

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

// A detail map (`mesh.DetailMap`): its textures repeated across the mesh, projected along each of the
// mesh's axes — along x as (z, -y), along y as (x, -z), along z as (x, -y), image up along +y, +z and
// +y — and blended by how squarely the surface faces each axis. Each is taken against itself averaged
// over one of the mesh's texels or a pixel, whichever is larger — the mip level `coarse`, past the last
// for a mesh with no texture — so it adds only what is finer than the mesh's own textures show, and
// nothing once a pixel spans more than a texel of the mesh's.
struct Detail {
  // Mesh units a texel of the mesh's own textures spans, 0 with none.
  float texel;
  // Mesh units a pixel spans, along the way it spans most.
  float pixel;
  // How much of it is laid: its strength.
  float weight;
  // How squarely the surface faces the mesh's x, y and z, summing to 1.
  vec3 facing;
  // The mesh's axes in the world.
  mat3 axes;
};

// The detail's projections of a point in repeats of it: the mesh's own space times its repeats to a
// unit.
vec2 projectDetailX(vec3 local) { return vec2(local.z, -local.y); }
vec2 projectDetailY(vec3 local) { return vec2(local.x, -local.z); }
vec2 projectDetailZ(vec3 local) { return vec2(local.x, -local.y); }

// The detail level of one of the mesh's texels, or a pixel where that is larger, on a detail texture of
// `size` texels repeated `repeats` to a unit.
float findCoarseLevel(Detail detail, float repeats, vec2 size) {
  if (detail.texel == 0.0) return 32.0;
  return max(log2(max(detail.texel, detail.pixel) * repeats * max(size.x, size.y)), 0.0);
}

// A detail texture's three projections at `at` blended by facing: at mip level `lod`, or at the level
// the pixel spans for a `lod` below zero.
vec4 sampleDetail(uint texture_index, uint sampler_index, Detail detail, vec3 at, float lod) {
  vec4 x, y, z;
  if (lod < 0.0) {
    x = texture(sampler2D(u_textures[nonuniformEXT(texture_index)], u_samplers[nonuniformEXT(sampler_index)]), projectDetailX(at));
    y = texture(sampler2D(u_textures[nonuniformEXT(texture_index)], u_samplers[nonuniformEXT(sampler_index)]), projectDetailY(at));
    z = texture(sampler2D(u_textures[nonuniformEXT(texture_index)], u_samplers[nonuniformEXT(sampler_index)]), projectDetailZ(at));
  } else {
    x = textureLod(sampler2D(u_textures[nonuniformEXT(texture_index)], u_samplers[nonuniformEXT(sampler_index)]), projectDetailX(at), lod);
    y = textureLod(sampler2D(u_textures[nonuniformEXT(texture_index)], u_samplers[nonuniformEXT(sampler_index)]), projectDetailY(at), lod);
    z = textureLod(sampler2D(u_textures[nonuniformEXT(texture_index)], u_samplers[nonuniformEXT(sampler_index)]), projectDetailZ(at), lod);
  }
  return x * detail.facing.x + y * detail.facing.y + z * detail.facing.z;
}

// A normal texel's slope: how far it rises along its +u and its image-up for a step out of the surface.
vec2 findSlope(vec4 texel) {
  vec3 n = texel.xyz * 2.0 - 1.0;
  return n.xy / max(n.z, 1e-3);
}

// What the detail's color multiplies the base color by: its texel over its average at the coarse level,
// blended in by the detail's weight.
vec3 findDetailColor(Draw draw, Detail detail, vec3 at) {
  uint index = draw.detail.x;
  uint sampler_index = draw.detail.z;
  float coarse = findCoarseLevel(detail, draw.detail_factors.x, vec2(textureSize(sampler2D(u_textures[nonuniformEXT(index)], u_samplers[nonuniformEXT(sampler_index)]), 0)));
  vec3 fine = sampleDetail(index, sampler_index, detail, at, -1.0).rgb;
  vec3 average = sampleDetail(index, sampler_index, detail, at, coarse).rgb;
  return mix(vec3(1.0), fine / max(average, vec3(1e-4)), detail.weight);
}

// The way the detail's normals tilt the surface, in the world: each projection's slope less its
// average at the coarse level, along that projection's axes, blended by facing.
vec3 findDetailTilt(Draw draw, Detail detail, vec3 at) {
  uint index = draw.detail.y;
  uint sampler_index = draw.detail.w;
  float coarse = findCoarseLevel(detail, draw.detail_factors.x, vec2(textureSize(sampler2D(u_textures[nonuniformEXT(index)], u_samplers[nonuniformEXT(sampler_index)]), 0)));
  // Each projection apart, since each tilts along its own axes.
  vec2 x = findSlope(textureLod(sampler2D(u_textures[nonuniformEXT(index)], u_samplers[nonuniformEXT(sampler_index)]), projectDetailX(at), coarse));
  vec2 y = findSlope(textureLod(sampler2D(u_textures[nonuniformEXT(index)], u_samplers[nonuniformEXT(sampler_index)]), projectDetailY(at), coarse));
  vec2 z = findSlope(textureLod(sampler2D(u_textures[nonuniformEXT(index)], u_samplers[nonuniformEXT(sampler_index)]), projectDetailZ(at), coarse));
  x = findSlope(texture(sampler2D(u_textures[nonuniformEXT(index)], u_samplers[nonuniformEXT(sampler_index)]), projectDetailX(at))) - x;
  y = findSlope(texture(sampler2D(u_textures[nonuniformEXT(index)], u_samplers[nonuniformEXT(sampler_index)]), projectDetailY(at))) - y;
  z = findSlope(texture(sampler2D(u_textures[nonuniformEXT(index)], u_samplers[nonuniformEXT(sampler_index)]), projectDetailZ(at))) - z;
  vec3 local = detail.facing.x * vec3(0.0, x.y, x.x) + detail.facing.y * vec3(y.x, 0.0, y.y) + detail.facing.z * vec3(z.x, z.y, 0.0);
  return detail.axes * local * detail.weight;
}

// The surface's normal: its vertex normal, bent by its normal texture where it has one and by its
// detail map's, turned to face the viewer on a double-sided material's back.
vec3 findNormal(Draw draw, Detail detail, vec3 at) {
  vec3 n = normalize(in_normal);
  if (draw.textures.z != no_texture) {
    // Made square to the normal, which interpolation leaves it not quite.
    vec3 t = normalize(in_tangent.xyz - n * dot(n, in_tangent.xyz));
    vec3 b = cross(n, t) * in_tangent.w;
    vec3 texel = sampleOr(draw.textures.z, draw.samplers.z, vec4(0.5, 0.5, 1.0, 1.0)).xyz * 2.0 - 1.0;
    texel.xy *= draw.factors.z;
    n = normalize(t * texel.x + b * texel.y + n * texel.z);
  }
  if (draw.detail.y != no_texture) n = normalize(n + findDetailTilt(draw, detail, at));
  return gl_FrontFacing ? n : -n;
}

// How a detail map lays over this fragment, from how far apart neighboring pixels are on the mesh and
// on its texture. Called by every fragment, the derivatives needing all of them.
Detail findDetail(Draw draw) {
  Detail detail;
  vec3 local_x = dFdx(in_local);
  vec3 local_y = dFdy(in_local);
  vec2 uv_x = dFdx(in_texcoord);
  vec2 uv_y = dFdy(in_texcoord);
  // The texture the detail must be finer than: the base color's, else the normals'.
  uint base_index = draw.textures.x != no_texture ? draw.textures.x : draw.textures.z;
  uint base_sampler = draw.textures.x != no_texture ? draw.samplers.x : draw.samplers.z;
  detail.texel = 0.0;
  detail.pixel = max(length(local_x), length(local_y));
  detail.weight = clamp(draw.detail_factors.y, 0.0, 1.0);
  if (base_index != no_texture) {
    vec2 size = vec2(textureSize(sampler2D(u_textures[nonuniformEXT(base_index)], u_samplers[nonuniformEXT(base_sampler)]), 0));
    float texels_per_pixel = max(length(uv_x * size), length(uv_y * size));
    detail.texel = detail.pixel / max(texels_per_pixel, 1e-8);
  }
  detail.axes = mat3(normalize(draw.model[0].xyz), normalize(draw.model[1].xyz), normalize(draw.model[2].xyz));
  vec3 facing = abs(transpose(detail.axes) * normalize(in_normal));
  facing = facing * facing;
  facing = facing * facing;
  detail.facing = facing / (facing.x + facing.y + facing.z);
  return detail;
}

void main() {
  Draw draw = push_constants.draws.draws[in_draw];
  FrameData frame = push_constants.frames.frame;
  Detail detail = findDetail(draw);
  vec3 at = in_local * draw.detail_factors.x;
  vec4 base = draw.base_color * sampleOr(draw.textures.x, draw.samplers.x, vec4(1.0));
  if (draw.detail.x != no_texture) base.rgb *= findDetailColor(draw, detail, at);
  // Roughness in green, metallic in blue, as glTF packs them.
  vec4 packed = sampleOr(draw.textures.y, draw.samplers.y, vec4(1.0));
  // Occlusion darkens the ambient alone: it says how much of the sky a point sees.
  float occlusion = 1.0 + draw.factors.w * (sampleOr(draw.textures.w, draw.samplers.w, vec4(1.0)).r - 1.0);
  vec3 n = findNormal(draw, detail, at);
  vec3 emissive = draw.emissive_cutoff.rgb * sampleOr(draw.more_textures.x, draw.more_samplers.x, vec4(1.0)).rgb;
  // Every texture is read above, before a masked material's cut: a fragment it discards leaves its quad,
  // whose derivatives choose the mip level each read takes.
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
  float metallic = clamp(draw.factors.x * packed.b, 0.0, 1.0);
  float roughness = clamp(draw.factors.y * packed.g, 0.045, 1.0);
  float a = roughness * roughness;
  vec3 v = normalize(frame.camera_position.xyz - in_world);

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
  color += emissive;
  frag_color = vec4(color, alpha);
}

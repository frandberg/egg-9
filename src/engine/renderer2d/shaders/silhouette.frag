#version 450
// A region's effects over its flat color, premultiplied — each slot toned as it was drawn flat
// (`batch_ranked.frag`) — onto the silhouette images' effect color: the shade, where the silhouette
// moved toward the light leaves it; the shadow a later slot casts away from the light onto this pixel's
// slot; the inner edge, where a later slot drawing one lies within its width of this pixel's earlier
// one, faded near the later slot's bone; and under whatever of the silhouette does not cover the pixel whole, the
// outline, as far out as its width.
#extension GL_ARB_shading_language_include : require
#include "bindless.glsl"
#include "silhouette.glsl"

layout(location = 0) in flat uint v_region;

layout(location = 0) out vec4 frag_color;

Region region;

bool isInside(ivec2 texel) {
  return all(greaterThanEqual(texel, region.rect.xy)) && all(lessThan(texel, region.rect.xy + region.rect.zw));
}

// The flat color, premultiplied; nothing outside the region, whatever a neighbor holds.
vec4 fetchColor(ivec2 texel) {
  if (!isInside(texel)) return vec4(0.0);
  return texelFetch(sampler2D(u_textures[push_constants.flat_index], u_samplers[push_constants.sampler_index]), texel, 0);
}

// A rank at the texel from the image at `index`, from 1; 0 where no slot is, or outside the region.
uint fetchRankOf(uint index, ivec2 texel) {
  if (!isInside(texel)) return 0u;
  return uint(texelFetch(sampler2D(u_textures[index], u_samplers[push_constants.sampler_index]), texel, 0).r * 255.0 + 0.5);
}

// The rank of the slot the texel shows: the topmost covering at least half of it. What every effect is
// decided by, so where one slot's edge lies is where it is seen, not where its faintest fringe reaches.
uint fetchShown(ivec2 texel) {
  return fetchRankOf(push_constants.shown_index, texel);
}

Member findMember(uint rank) {
  return push_constants.members.members[region.first_member + rank - 1u];
}

// How much of a pixel `distance` pixels from one the silhouette covers lies within `width` of it: whole
// up to `width`, the pixel's share across its last pixel. A pixel next to the silhouette's edge is 1 out,
// its center half a pixel past the edge.
float coverWithin(float distance, float width) {
  return clamp(width + 1.0 - distance, 0.0, 1.0);
}

// How much of a later slot's inner edge shows at `center`: by its fade from its bone, when it has one.
float fadeEdge(Member member, vec2 center) {
  if ((member.flags & edge_fade_bit) == 0u) return 1.0;
  float distance = length(center - member.edge_from);
  if (member.edge_far <= member.edge_near) return distance >= member.edge_far ? 1.0 : 0.0;
  return clamp((distance - member.edge_near) / (member.edge_far - member.edge_near), 0.0, 1.0);
}

void main() {
  region = push_constants.regions.regions[v_region];
  ivec2 texel = ivec2(gl_FragCoord.xy);
  vec2 center = vec2(texel) + 0.5;
  vec4 color = fetchColor(texel);
  // A pixel no slot covers half of shows the topmost covering any of it: a faint fringe over nothing.
  uint rank = fetchShown(texel);
  if (rank == 0u) rank = fetchRankOf(push_constants.ranks_index, texel);

  // Sampled once over a disc as wide as the widest of the outline and the inner edge.
  float reach = max(region.outline_width, rank > 0u ? region.edge_width : 0.0);
  int radius = int(ceil(reach));
  float outline = 0.0;
  float edge = 0.0;
  for (int y = -radius; y <= radius; ++y) {
    for (int x = -radius; x <= radius; ++x) {
      ivec2 at = texel + ivec2(x, y);
      float distance = length(vec2(x, y));
      if (region.outline_width > 0.0) outline = max(outline, fetchColor(at).a * coverWithin(distance, region.outline_width));
      if (rank > 0u && region.edge_width > 0.0) {
        uint other = fetchShown(at);
        if (other > rank) {
          Member later = findMember(other);
          if ((later.flags & edge_bit) != 0u) edge = max(edge, coverWithin(distance, region.edge_width) * fadeEdge(later, center));
        }
      }
    }
  }

  if (rank > 0u) {
    if (region.shade_darkness > 0.0) {
      // Where the silhouette moved toward the light leaves this pixel: what lies away from the light of
      // it is outside.
      ivec2 behind = ivec2(floor(center - region.toward_light * region.shade_offset));
      color.rgb *= 1.0 - region.shade_darkness * (1.0 - fetchColor(behind).a);
    }

    // A later slot casting a shadow lies toward the light of this pixel by its offset: the pixel is
    // under its silhouette moved away from the light.
    float shadow = 0.0;
    for (uint later = rank + 1u; later <= region.member_count; ++later) {
      Member caster = findMember(later);
      if (caster.shadow_darkness <= 0.0) continue;
      if (fetchShown(ivec2(floor(center + region.toward_light * caster.shadow_offset))) == later) shadow = max(shadow, caster.shadow_darkness);
    }
    color.rgb *= 1.0 - shadow;

    color.rgb = mix(color.rgb, region.edge_color.rgb * color.a, edge * region.edge_color.a);
  }

  // Under what of the silhouette leaves the pixel uncovered.
  float outline_alpha = region.outline_color.a * outline;
  frag_color = color + (1.0 - color.a) * vec4(region.outline_color.rgb * outline_alpha, outline_alpha);
}

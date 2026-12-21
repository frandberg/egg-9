// A slot of a silhouette region as the silhouette pass's records hold it — read by the pass drawing the
// slots flat (`batch_ranked.frag`), which tones each, and by the effect pass (`silhouette.frag`) — and
// the buffer of them, pulled by its GPU address.
#extension GL_EXT_buffer_reference : require

// Must match `GpuMember` in `SilhouettePass.zig`, whose comptime asserts pin its std430 layout.
struct Member {
  vec2 tone_from;
  float tone;
  float tone_distance;
  vec2 edge_from;
  float edge_near;
  float edge_far;
  float shadow_offset;
  // 0 casts none.
  float shadow_darkness;
  uint flags;
  uint padding;
};

const uint tone_gradient_bit = 1u;
const uint edge_fade_bit = 2u;
// It draws the inner edge on the earlier slots it lies over.
const uint edge_bit = 4u;

layout(buffer_reference, std430, buffer_reference_align = 16) readonly buffer Members {
  Member members[];
};

// What the slot's color is multiplied by at `center`, in the silhouette images' pixels: its tone, faded
// in from its point when it has a gradient.
float findTone(Member member, vec2 center) {
  if ((member.flags & tone_gradient_bit) == 0u) return member.tone;
  return mix(1.0, member.tone, clamp(length(center - member.tone_from) / member.tone_distance, 0.0, 1.0));
}

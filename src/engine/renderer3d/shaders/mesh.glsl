// What the 3D forward pass's two stages share: a mesh's vertices, the draws, the frame, and the push
// constants that reach them — each a buffer read by address (`GL_EXT_buffer_reference`), so nothing is
// bound but the global tables. Must match `ForwardPass.zig`, which asserts the layouts.
#extension GL_EXT_buffer_reference : require

// A vertex as `asset.MeshLayout.Vertex` lays it out: three 16-byte rows.
struct Vertex {
  vec4 position_u;
  vec4 normal_v;
  // The direction +u runs, and in w the sign that makes cross(normal, tangent) * w the direction the
  // normal texture's green points.
  vec4 tangent;
};

layout(buffer_reference, std430, buffer_reference_align = 16) readonly buffer Vertices {
  Vertex vertices[];
};

// One submesh drawn: its placement and its material. `ForwardPass.Draw`.
struct Draw {
  mat4 model;
  // The model's upper 3x3's cofactors, its determinant's sign applied: what a normal is carried by,
  // square to its surface under any stretch, once normalized.
  vec4 normal_matrix[3];
  vec4 base_color;
  // The emissive color, and the alpha a masked material is cut below.
  vec4 emissive_cutoff;
  // Metallic, roughness, the normal texture's scale and occlusion's strength.
  vec4 factors;
  // Global table indices, `no_texture` for none: base color, metallic-roughness, normal, occlusion.
  uvec4 textures;
  // The emissive texture, then `flags`, then the level a submesh drawn by its levels is drawn at.
  uvec4 more_textures;
  // The samplers each texture is read through, in the same order.
  uvec4 samplers;
  uvec4 more_samplers;
  // The detail map's color and normal textures, `no_texture` for none, then their samplers.
  uvec4 detail;
  // How many times the detail repeats in one of the mesh's units, and its strength.
  vec4 detail_factors;
};

layout(buffer_reference, std430, buffer_reference_align = 16) readonly buffer Draws {
  Draw draws[];
};

// A point light. `ForwardPass.PointLight`.
struct PointLight {
  // Its position, and how far it reaches.
  vec4 position_range;
  // Its color times its intensity.
  vec4 radiance;
};

layout(buffer_reference, std430, buffer_reference_align = 16) readonly buffer PointLights {
  PointLight lights[];
};

// Each cluster's run of the light list: its offset and its count. `LightClusters.Cell`.
layout(buffer_reference, std430, buffer_reference_align = 16) readonly buffer ClusterCells {
  uvec2 cells[];
};

// The lights of every cluster, by their index in `PointLights`, each cluster's in a run.
layout(buffer_reference, std430, buffer_reference_align = 16) readonly buffer ClusterLights {
  uint indices[];
};

// The clusters' grid (`LightClusters.zig`).
const uint cluster_tiles_x = 16u;
const uint cluster_tiles_y = 9u;
const uint cluster_slices = 24u;

// What every draw of a frame shares. `ForwardPass.FrameData`.
struct FrameData {
  // The light everything gets before any light adds to it, linear.
  vec4 ambient;
  vec4 camera_position;
  // Toward the sun, w 1 when there is one; its color times its intensity.
  vec4 sun_direction;
  vec4 sun_radiance;
  PointLights lights;
  uint light_count;
  // The shadow map's global index, `no_texture` for none; the sun's view it was drawn through.
  uint shadow_map;
  mat4 shadow_view_projection;
  // A map texel's side in world units, how far from the camera shadows reach, and the map's sampler.
  float shadow_texel;
  float shadow_distance;
  uint shadow_sampler;
  // Non-zero at four samples, where a masked edge is written as the share of a pixel it covers.
  uint alpha_to_coverage;
  // The point lights by cluster: each cluster's run, and the runs.
  ClusterCells cluster_cells;
  ClusterLights cluster_lights;
  // A point's depth ahead of the eye: dot(xyz, world) + w.
  vec4 depth_axis;
  // A tile's side in pixels; a fragment's slice is floor(x * scale - bias), x its depth or, when
  // `cluster_logarithmic`, the depth's logarithm.
  vec2 cluster_tile;
  float cluster_slice_scale;
  float cluster_slice_bias;
  uint cluster_logarithmic;
  // How surfaces are colored: `ForwardPass.Coloring`, one of the `coloring_*`.
  uint coloring;
};

const uint coloring_lit = 0u;
const uint coloring_triangles = 1u;
const uint coloring_clusters = 2u;

layout(buffer_reference, std430, buffer_reference_align = 16) readonly buffer Frames {
  FrameData frame;
};

#include "clusters.glsl"

// A cluster pipeline's mesh stage (`cluster.mesh`) reads its visible list where a submesh's vertex stage
// reads its vertices, and its instances after the frame; the fragment stages read the draws and the
// frame alike. The cull has constants of its own.
#ifndef CLUSTER_CULL
layout(push_constant) uniform PushConstants {
  mat4 view_projection;
#ifdef CLUSTERS
  VisibleClusters visible;
#else
  Vertices vertices;
#endif
  Draws draws;
  Frames frames;
#ifdef CLUSTERS
  ClusterInstances instances;
#endif
} push_constants;
#endif

const uint no_texture = 0xffffffffu;
// `Draw.more_textures.y`'s bits.
const uint flag_double_sided = 1u;
